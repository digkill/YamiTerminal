# Yami Terminal website

Install the locked dependencies with `npm ci`. Use `npm run dev` to preview or `npm run build` to type-check and build the static site in `dist/`.

The download link points to `/releases/Yami-Terminal-0.12.0-arm64.dmg`. Place the signed, notarized DMG in the built site's `releases/` directory before deployment. On Coolify the Yami Terminal application serves the built files with nginx.

The macOS update checker looks for a stable Git tag such as `v0.12.0` in the public repository and checks that the matching `/releases/Yami-Terminal-0.12.0-arm64.dmg` is available on yamiterm.com. Keep the tag, disk image filename and app marketing version in sync when publishing.
