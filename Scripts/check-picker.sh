#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -swift-version 6 -emit-library -static -emit-module -module-name WendCore Sources/WendCore/*.swift -o build/libWendCore.a -emit-module-path build/WendCore.swiftmodule
swiftc -swift-version 6 -I build -L build -lWendCore Sources/WendApp/PickerController.swift Sources/WendApp/PickerView.swift Scripts/check-picker.swift -o build/check-picker
build/check-picker
