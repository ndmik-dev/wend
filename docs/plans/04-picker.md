# Picker refresh

Keep the opaque 330 pt list near the pointer. Give profiles initials and browser badges, keep app icons for ordinary targets, and keep rule creation on the selected row so moving to the action cannot select another profile. Remove search. Preserve access to every target, copy, rule creation, queueing and cancel.

## 1. Navigation
- [x] Test first and replace filtering with pages of nine. Keep Copy separate, number each page, support arrow navigation and pointer controls. Update the picker contract and keyboard instructions.

## 2. Native view
- [x] Test profile presentation with synthetic data, including ambiguous names and fallback profiles.
- [x] Implement the SwiftUI list, selected action, page controls and rule view. Verify both appearances.

## 3. Delivery
- [x] Run Swift tests, native picker checks and release bundle verification. Capture the real picker with sample data.

## 4. Profile identity on generated configurations
- [x] Reproduce prefixed names and missing colors, then shorten browser prefixes for display and assign distinct initials and fallback colors. Preserve target IDs, explicit colors and custom names.
- [x] Check native renders, rebuild, install and reopen the picker.
