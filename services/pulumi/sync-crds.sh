#!/usr/bin/env bash

set -eo pipefail
# Preserve errexit when collecting command output.
shopt -s inherit_errexit

cd "$(dirname "$0")"

function ensure_installed {
    if ! command -v $1 &> /dev/null; then
        echo "$1 is not installed, please install it before running this script"
        exit 1
    fi

}

function ensure_yq {
    ensure_installed yq

    # https://github.com/mikefarah/yq/blob/ef6fb92e7f314e7f0ef49da4385458271203119a/cmd/version.go#L28
    if ! yq --version | grep -q "yq (https://github.com/mikefarah/yq/)"; then
        echo "Your yq version is not supported, please download the latest version from https://github.com/mikefarah/yq/" 1>&2
        exit 1
    fi
}

ensure_installed helm
ensure_installed crd2pulumi
ensure_installed pnpm
ensure_yq

function save_crds {
    local crds_file=$1
    local source=$2
    local crds
    crds="$(yq '. | select(.kind == "CustomResourceDefinition")')"

    if [ -z "$crds" ]; then
        echo "No CRDs found in $source" >&2
        return 1
    fi

    mkdir -p "$(dirname "$crds_file")"
    printf '%s\n' "$crds" > "$crds_file"
    printf '%s\n' "$crds_file"
}

function download_crds_from_helm {
    local chart_id=$1
    local chart_version=$2
    local dir=$3

    local rendered
    rendered="$(helm show crds "$chart_id" --version "$chart_version")"
    save_crds "$dir/$chart_id.yaml" "$chart_id:$chart_version" <<< "$rendered"
}

function download_crds_from_helm_template {
    local chart_id=$1
    local chart_version=$2
    local name=$3
    local options=$4
    local dir=$5
    local -a template_args
    read -r -a template_args <<< "${options//$'\n'/ }"

    local rendered
    rendered="$(helm template "$name" "$chart_id" --version "$chart_version" --dry-run=client --include-crds "${template_args[@]}")"
    save_crds "$dir/$chart_id.yaml" "$chart_id:$chart_version" <<< "$rendered"
}

function download_crds_with_curl {
    local name=$1
    local url=$2
    local dir=$3

    local rendered
    rendered="$(curl --fail --silent --show-error --location "$url")"
    save_crds "$dir/$name.yaml" "$url" <<< "$rendered"
}

function add_repositories {
    local charts_file=$1

    echo "[Helm] Adding repositories" 1>&2

    local repository_list
    repository_list="$(yq -o=j -I=0 '.repositories[]' "$charts_file")"
    while IFS= read -r repository; do
        [ -n "$repository" ] || continue
        local name="$(echo "$repository" | yq '.name')"
        local url="$(echo "$repository" | yq '.url')"

        helm repo add "$name" "$url" --force-update
    done <<< "$repository_list"

    helm repo update
}

function download_crds {
    local charts_file=$1
    local dir=$2

    local manifests
    manifests="$(yq -o=j -I=0 '.manifests[]' "$charts_file")"
    while IFS= read -r manifest; do
        [ -n "$manifest" ] || continue

        local type
        type="$(echo "$manifest" | yq '.type')"
        case "$type" in
            helm|template)
                local chart_id chart_version
                chart_id="$(echo "$manifest" | yq '.chart')"
                chart_version="$(echo "$manifest" | yq '.version // "*"')"
                echo "[Helm] Downloading CRDs for $chart_id:$chart_version ($type)" >&2

                if [ "$type" = helm ]; then
                    download_crds_from_helm "$chart_id" "$chart_version" "$dir"
                else
                    local options
                    options="$(echo "$manifest" | yq '.options // ""')"
                    download_crds_from_helm_template "$chart_id" "$chart_version" "${chart_id##*/}" "$options" "$dir"
                fi
                ;;
            curl)
                local name url
                name="$(echo "$manifest" | yq '.name')"
                url="$(echo "$manifest" | yq '.url')"
                echo "[Curl] Downloading CRDs for $name" >&2
                download_crds_with_curl "$name" "$url" "$dir"
                ;;
            *)
                echo "Unsupported CRD source type: $type" >&2
                return 1
                ;;
        esac
    done <<< "$manifests"
}

function patch_crds_package() {
    local crds_package=$1
    yq -i '.version = "0.0.0"' -oj "$crds_package/package.json"
    yq -i '.exports.["."] = "./bin/index.js"' -oj "$crds_package/package.json"
}

function build_crds_package() {
    local crds_package=$1
    pnpm install --use-stderr
    pnpm run -C "$crds_package" build > /dev/null
}

rm -rf crds/

SPEC_FILE="crds.yaml"
CRDS_PROJECT_DIR="crds/nodejs/"

# 1. Add helm repositories
echo
add_repositories "$SPEC_FILE"

# 2. Download CRDs from sources
echo
downloaded_crds="$(download_crds "$SPEC_FILE" "$(dirname "$CRDS_PROJECT_DIR")/.tmp")"
if [ -z "$downloaded_crds" ]; then
    echo "No CRDs downloaded from $SPEC_FILE" >&2
    exit 1
fi
mapfile -t crd_paths <<< "$downloaded_crds"

# 3. Generate Pulumi CRDs package
echo
crd2pulumi -n "${crd_paths[@]}"

# 4. Patch and build Pulumi CRDs package
echo
patch_crds_package "$CRDS_PROJECT_DIR"
build_crds_package "$CRDS_PROJECT_DIR"

if [ ! -s "${CRDS_PROJECT_DIR}bin/index.d.ts" ]; then
    echo "Pulumi CRD type declarations were not generated" >&2
    exit 1
fi

echo
echo "CRDs synced successfully."
