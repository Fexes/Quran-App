# Launcher artwork

`logo.svg` is the full-bleed master for the parchment icon. The geometric lattice from `HeaderPatternBackdrop` runs around the four edges and fades toward the center. `logo_round.svg` uses the same lattice with a circular fade and transparent corners. Both draw the Quran lettering as paths. `logo.png` and `logo_round.png` are their 1024px exports.

| Platform | Resources |
| --- | --- |
| iOS and iPadOS | `ios/Runner/Assets.xcassets/AppIcon.appiconset` contains opaque, square PNGs sized by `Contents.json`. The OS rounds the corners. |
| Android 8 and later | The `mipmap-anydpi-v26` entries use square and round versions of the parchment layer and share `drawable/ic_launcher_foreground.xml`. The launcher applies its own mask. |
| Android themed icons | The adaptive icon reuses the vector foreground as the monochrome layer, so the system tints the star and lettering together. |
| Android 7 | The density-specific `ic_launcher.png` and `ic_launcher_round.png` provide baked rounded-square and circular masks. Sizes run from 48px to 192px. |

For the Android adaptive layers, the 512-unit master occupies the central 72dp of a 108dp canvas. The parchment and lattice extend into the outer margin. The centered star and lettering fit inside the 66dp safe zone, including the star's stroke.

Earlier launcher designs are documented in [the concept archive](../../docs/design/app-icon-concepts/README.md).

- [Android adaptive icons](https://developer.android.com/develop/ui/compose/system/icon_design_adaptive)
- [Apple app icons](https://developer.apple.com/design/human-interface-guidelines/app-icons)
