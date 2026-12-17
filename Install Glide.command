#!/bin/bash
set -euo pipefail
cd -- "$(dirname "$0")"

if ! /usr/bin/xcrun swiftc -typecheck - >/dev/null 2>&1 <<'SWIFT'
#if !compiler(>=6.2)
#error("Swift 6.2 is required")
#endif
SWIFT
then
    echo "Glide needs macOS and Swift 6.2 or newer. Install Xcode 26 or later and open it once."
    exit 1
fi

echo "Building Glide from this folder. No administrator access or API key is needed."
/usr/bin/make install INSTALL_DIR="$HOME/Applications"
if [[ ${1:-} == "--no-open" ]]; then exit 0; fi
echo "Opening Glide. Close setup and open the notch menu to preview the overlay without a key."
/usr/bin/open "$HOME/Applications/Glide.app"
