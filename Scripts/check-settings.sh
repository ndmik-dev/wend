#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p build/check-ui
swiftc -swift-version 6 -emit-library -static -emit-module -module-name WendCore Sources/WendCore/*.swift -o build/check-ui/libWendCore.a -emit-module-path build/check-ui/WendCore.swiftmodule
swiftc -swift-version 6 -I build/check-ui -L build/check-ui -lWendCore $(find Sources/WendApp -name '*.swift' ! -name main.swift) Scripts/check-settings.swift -o build/check-ui/settings
build/check-ui/settings
