# m3e

Material 3 Expressive (M3E) components for Flutter that [`material_ui`](https://pub.dev/packages/material_ui) doesn't have yet. When it gets one, ours goes away (ADR-0082).

The code is a port of [Compose Material 3](https://github.com/androidx/androidx/tree/androidx-main/compose/material3/material3), so this package has the license of the original, [Apache 2.0](LICENSE). It knows nothing about Bayun. Only `packages/design` may import it.

**Every component needs these three lists here:** where it differs from Compose or the Material guidelines and why, which parts wait, and what isn't ported at all.

## Navigation rail

`ExpressiveNavigationRail` is a port of `WideNavigationRail` and `WideNavigationRailItem`, read at commit [`f937bb8`](https://github.com/androidx/androidx/tree/f937bb84b91c7b2f3bbf988b5c5b533c9c7f9be5/compose/material3/material3/src/commonMain/kotlin/androidx/compose/material3). Sizes, colours and text styles come from its tokens. The guidelines are at <https://m3.material.io/components/navigation-rail/overview>, read on 2026-12-28.

### Differences

| What | Compose or the guidelines | Here | Why |
|---|---|---|---|
| Width when collapsed | Compose: always 96 dp | at least 96 dp, wider when a label needs it | At 200% text a long word would break in the middle. The guidelines want the whole label visible. |
| Low window | Compose: the rail doesn't scroll | it scrolls | A phone on its side or 200% text would hide the last places. |
| Label with more lines | Compose: no extra space | 8 dp above and below when expanded, 8 dp at the sides when collapsed | Large text would touch the edges. |
| Icon of the selected place | Compose: the caller decides. Guidelines: filled | a filled icon is a required parameter | Colour must not be the only sign. |
| Target | Compose: as wide as the item. Guidelines: as wide as the rail | as wide as the rail | Follows the guidelines. The ripple still shows only on the indicator. |
| Growth of the indicator | Compose: from the leading edge. Guidelines: from the centre of the icon | from the centre of the indicator | Follows the guidelines when collapsed. When expanded, the centre is between the icon and the label. |
| Label while the rail changes | Compose: jumps from below the icon to its side and fades | folds towards the icon, moves halfway and unfolds | The rail and its items change size without a jump. |
| Colour of the label | Compose: animated | changes at once | Simpler, and the indicator already shows the change. |
| Springs | Compose: from the motion scheme of the theme, by default the standard one | always the expressive one | `material_ui` has the springs, but no motion scheme in its theme. |
| Reduced motion | Compose: left to the system | no animation at all | ADR-0063. |
| Arrow keys | Guidelines: move between places | the same, with shortcuts of our own | In a browser Flutter uses the arrows only for scrolling. |
| Focus | Compose: a ring around the indicator | the whole row has the focus | The ring of Bayun surrounds whatever has the focus, and here that is the whole target. |
| Position for a screen reader | Compose: left to the system | "Tab 1 of 4" is a part of the label, except in a browser | The same as the rail in `material_ui`. Browsers count tabs by themselves. |
| Space after the items | Compose: 4 dp only between collapsed items, no space at the end of expanded ones | 4 dp also after the last one, 20 dp at the end | Simpler. It changes nothing visible, except that a very long label wraps a little earlier. |
| Header | Compose: any content, placed by the caller | `menu`, placed by the rail | Bayun only needs the button, and it stays in line with the icons. |
| State | Compose: `WideNavigationRailState` | `expanded`, kept by the caller | The usual way in Flutter. |

Material advises three to seven places. Bayun starts with two and gets more with the next stages (ADR-0031).

### Parts that wait

Bayun doesn't use them yet:

- the modal rail, which opens over the content, with its scrim and Android's predictive back
- a rail that hides completely when it collapses
- a floating action button under the menu
- badges
- items in the middle of the height
- places that only the expanded rail shows
- a divider, or a shadow over content that scrolls sideways
- an indicator as wide as the rail
- items without a label, and disabled ones
- the narrow collapsed rail, 80 dp wide
- colours and shapes of its own, except the background

## Not ported

Only the navigation rail is ported. This is what else M3E has, compared with `material_ui` 1.14.0 and the community package on 2026-12-28. A name in the last column only says that the package has such a widget. We haven't tried it with a keyboard, a screen reader and large text, except for the navigation bar. Before we port a component, we follow the order from ADR-0035.

| Component | In Compose | In `material_ui` | In `material_3_expressive` 1.2.5 |
|---|---|---|---|
| App bars | `MediumFlexibleTopAppBar`, `LargeFlexibleTopAppBar`, `FlexibleBottomAppBar` | [open](https://github.com/flutter/flutter/issues/184935) | `M3EAppBar` |
| Navigation bar | `ShortNavigationBar` | [open](https://github.com/flutter/flutter/issues/184942) | `M3ENavigationBar`, failed our check (ADR-0035) |
| Toolbars | `HorizontalFloatingToolbar`, `VerticalFloatingToolbar` | [open](https://github.com/flutter/flutter/issues/184949) | `M3EToolbar` |
| Button groups | `ButtonGroup` | [open](https://github.com/flutter/flutter/issues/184936) | `M3EButtonGroup` |
| Split buttons | `SplitButtonLayout` | [open](https://github.com/flutter/flutter/issues/184948) | `M3ESplitButton` |
| Larger floating buttons | `MediumFloatingActionButton`, `LargeFloatingActionButton` | [open](https://github.com/flutter/flutter/issues/196411), the basic one is ready | `M3EFab` |
| Extended floating buttons | `SmallExtendedFloatingActionButton` and larger | [open](https://github.com/flutter/flutter/issues/184938) | `M3EExtendedFab` |
| Menu of a floating button | `FloatingActionButtonMenu` | [open](https://github.com/flutter/flutter/issues/184939) | `M3EFabMenu` |
| Wavy progress bar | `LinearWavyProgressIndicator` | [open](https://github.com/flutter/flutter/issues/184945) | `M3EProgressIndicator` |
| Wavy progress circle | `CircularWavyProgressIndicator` | [open](https://github.com/flutter/flutter/issues/184946) | `M3EProgressIndicator` |
| Sliders | `Slider`, `VerticalSlider` | [open](https://github.com/flutter/flutter/issues/184947) | `M3ESlider` |
| Lists | `SegmentedListItem` | [open](https://github.com/flutter/flutter/issues/196232) | `M3EListItem` |
| Menus | `DropdownMenuPopup`, `DropdownMenuGroup` | [open](https://github.com/flutter/flutter/issues/196231) | `M3EMenu` |
| Search | `AppBarWithSearch`, `ExpandedFullScreenContainedSearchBar` | [open](https://github.com/flutter/flutter/issues/198543) | `M3ESearchBar` |
| Text fields | `TextField` | [open](https://github.com/flutter/flutter/issues/199315) | `M3ETextField` |
| Chips | `AssistChip`, `FilterChip` and others | [open](https://github.com/flutter/flutter/issues/198542) | `M3EChip` |
| Time pickers | `TimePicker`, `TimeScroll` | [open](https://github.com/flutter/flutter/issues/197016) | `M3ETimePickerDialog` |
| Scroll fields | `ScrollField` | [open](https://github.com/flutter/flutter/issues/197015) | nothing |

`material_ui` already has the expressive colours, typography, shapes, springs, common buttons, icon buttons, basic floating button and loading indicator.
