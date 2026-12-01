# Baileys WhatsApp Web version patch: context and removal

This is a temporary workaround. Remove it once upstream is fixed. The steps are
written so an agent can follow them directly.

## Problem

- On 2026-11-30, the WhatsApp channel (`family-bot`) failed with
  `WhatsApp Web connection closed during setup (status 405)` and gave up after
  12/12 attempts. `openclaw channels login --channel whatsapp` failed with
  `Connection Failure` before showing a QR code.
- Cause: `@openclaw/whatsapp` (2026.11.13 and beta 2026.12.1-beta.3) calls
  Baileys' `fetchLatestBaileysVersion()` (Baileys `7.0.0-rc14`). That function
  reads a constant from Baileys' GitHub repo (`2.3000.1043857760`) and reports
  it as `isLatest: true`, but WhatsApp now rejects that version with a 405.
  The live version from `https://web.whatsapp.com/sw.js` (`client_revision`,
  `1056643362` at the time) works.
- Upstream bug: https://github.com/WhiskeySockets/Baileys/issues/2943
- Verified with a throwaway session: the old version returned 405, and the live
  version produced a QR code.

## Workaround (commit `002117a`)

- `docker-entrypoint.sh`: `patch_baileys_wa_version()` runs on every start
  after `install_baked_plugins`. It finds
  `${OPENCLAW_CONFIG_DIR}/npm/projects/**/node_modules/baileys/lib/Utils/generics.js`
  and prepends to `fetchLatestBaileysVersion` a call to Baileys' own
  `fetchLatestWaWebVersion()`, returning that result when `isLatest` is true.
  Otherwise the original logic runs. The marker comment
  `shipyard-live-wa-version` makes the patch idempotent, and it skips (with a
  warning) if the function signatures change.
- Toggle: `OPENCLAW_PATCH_BAILEYS_WA_VERSION` (default `1`; `0` disables).
- `README.md`: the "WhatsApp Web version patch" section.
- The patch edits files in the persisted config volume
  (`~/docker/server-ai/openclaw/config` on grimlock). Plugin reinstalls replace
  them, and the next container start reapplies the patch.

## How to tell if upstream is fixed

Any of the following means the patch can go:

1. Baileys#2943 is closed with a fix, and a Baileys release containing it is
   the version that `@openclaw/whatsapp` depends on. Check with
   `npm view @openclaw/whatsapp@<version> dependencies.baileys`.
2. `@openclaw/whatsapp` stops using `fetchLatestBaileysVersion` (for example,
   it switches to `fetchLatestWaWebVersion`). Check with:
   `npm pack @openclaw/whatsapp@latest && tar xzf *.tgz && grep -rn fetchLatest package/dist`
3. An unpatched Baileys returns a version WhatsApp accepts. In the running
   container, compare `fetchLatestBaileysVersion()` from an unpatched copy with
   the `client_revision` in `https://web.whatsapp.com/sw.js`.

## Undo steps

1. In `docker-entrypoint.sh`, remove:
   - `: "${OPENCLAW_PATCH_BAILEYS_WA_VERSION:=1}"` near the top
   - the comment block and the `patch_baileys_wa_version()` function
   - the `patch_baileys_wa_version` call before `cd /app`
2. In `README.md`, remove the "WhatsApp Web version patch" section.
3. Delete this file (`docs/baileys-wa-version-patch.md`).
4. Commit, push, and wait for the "Publish image" workflow
   (`gh run watch <id> --exit-status`).
5. Clear the already-patched copies in the volume. The plugins only reinstall
   when the baked plugin spec checksum changes, so either:
   - rely on a plugin version bump in the new image to reinstall WhatsApp, or
   - force a reinstall by deleting the marker:
     `rm ~/docker/server-ai/openclaw/config/.shipyard-baked-plugins.sha256`
6. Deploy from `~/docker/server-ai`:
   `docker compose pull openclaw && docker compose up -d openclaw`
7. Verify with `docker logs openclaw_srv`:
   - there is no `shipyard: patched Baileys` line
   - `[whatsapp] Listening for WhatsApp inbound messages` appears, with no
     `status 405` retries
   - if the 405 returns, upstream isn't actually fixed. Revert the undo commit.
