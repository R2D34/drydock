# Project Instructions

## Package safety

- Package lifecycle scripts are disabled by default in the pi Docker container.
- Do not enable install scripts unless explicitly approved by the user.
- If a package requires postinstall/install/build scripts, stop and ask first.
- Prefer installing packages with scripts disabled, e.g. `npm install --ignore-scripts`, `pnpm install --ignore-scripts`.
- Do not run remote shell installers such as `curl ... | sh` or `wget ... | bash`.
