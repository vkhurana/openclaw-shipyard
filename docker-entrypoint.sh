#!/bin/sh
set -eu

: "${OPENCLAW_CONFIG_DIR:=/home/node/.openclaw}"
: "${OPENCLAW_WORKSPACE_DIR:=${OPENCLAW_CONFIG_DIR}/workspace}"
: "${OPENCLAW_BAKED_PLUGIN_PACK_DIR:=/opt/openclaw-plugin-packs}"
: "${OPENCLAW_INSTALL_BAKED_PLUGINS:=1}"
: "${OPENCLAW_PATCH_BAILEYS_WA_VERSION:=1}"
: "${HIMALAYA_CONFIG:=${OPENCLAW_CONFIG_DIR}/himalaya/config.toml}"
export HIMALAYA_CONFIG

# The config directory lives under the standard persisted auth/config mount.
# Credentials are deliberately not baked into the image.
mkdir -p "$(dirname "${HIMALAYA_CONFIG}")"

install_baked_plugins() {
  [ "${OPENCLAW_INSTALL_BAKED_PLUGINS}" != "0" ] || return 0
  spec_file="${OPENCLAW_BAKED_PLUGIN_PACK_DIR}/plugin-specs.txt"
  [ -s "${spec_file}" ] || return 0

  mkdir -p "${OPENCLAW_CONFIG_DIR}" "${OPENCLAW_WORKSPACE_DIR}"

  checksum="$(
    {
      # Include the install strategy so existing volumes are repaired when it changes.
      printf '%s\n' 'npm-registry-v1'
      cat "${spec_file}"
    } | sha256sum | awk '{ print $1 }'
  )"
  marker="${OPENCLAW_CONFIG_DIR}/.shipyard-baked-plugins.sha256"

  if [ -f "${marker}" ] && [ "$(cat "${marker}")" = "${checksum}" ]; then
    return 0
  fi

  while IFS= read -r package_spec; do
    [ -n "${package_spec}" ] || continue
    # Install directly from npm: local archives are considered untrusted by
    # recent OpenClaw versions and cannot access trusted runtime APIs.
    openclaw plugins install "npm:${package_spec}" --accept-capabilities --force --pin
  done < "${spec_file}"

  openclaw plugins registry --refresh
  printf '%s\n' "${checksum}" > "${marker}"
}

install_baked_plugins

# Baileys' fetchLatestBaileysVersion() returns a WhatsApp Web version constant
# from its GitHub repo, which can lag far enough behind that WhatsApp rejects
# connections with status 405. Make it prefer the live version published by
# web.whatsapp.com, falling back to the original behavior.
# https://github.com/WhiskeySockets/Baileys/issues/2943
patch_baileys_wa_version() {
  [ "${OPENCLAW_PATCH_BAILEYS_WA_VERSION}" != "0" ] || return 0
  [ -d "${OPENCLAW_CONFIG_DIR}/npm/projects" ] || return 0

  patch_tag='shipyard-live-wa-version'
  original='export const fetchLatestBaileysVersion = async (options = {}) => {'
  replacement="${original} /* ${patch_tag} */ const live = await fetchLatestWaWebVersion({ dispatcher: options.dispatcher }); if (live.isLatest) return live;"

  find "${OPENCLAW_CONFIG_DIR}/npm/projects" -path '*/node_modules/baileys/lib/Utils/generics.js' -type f |
    while IFS= read -r generics; do
      if grep -qF "${patch_tag}" "${generics}"; then
        continue
      fi
      if ! grep -qF "${original}" "${generics}" || ! grep -qF 'export const fetchLatestWaWebVersion' "${generics}"; then
        echo "shipyard: Baileys layout changed, not patching ${generics}" >&2
        continue
      fi
      sed -i "s|${original}|${replacement}|" "${generics}"
      echo "shipyard: patched Baileys to use the live WhatsApp Web version in ${generics}"
    done
}

patch_baileys_wa_version

cd /app
exec "$@"
