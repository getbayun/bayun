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
| Space above | Compose: always 44 dp | `topSpace`, 44 dp by default | Bayun uses 8 dp, so that the menu stands level with the app bar of the screen next to it. |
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
- badges with a number (the dot is `Badge` from `material_ui`, the same as in Compose)
- items in the middle of the height
- places that only the expanded rail shows
- a divider, or a shadow over content that scrolls sideways
- an indicator as wide as the rail
- items without a label, and disabled ones
- the narrow collapsed rail, 80 dp wide
- colours and shapes of its own, except the background

## Text field

`expressiveTextFieldTheme` is a port of `roundedShape` and `tonalColors` from `TextFieldDefaults`, read at commit [`aa25a16`](https://github.com/androidx/androidx/tree/aa25a16c3e33385cb5cd5a12261e4aee2fc312a4/compose/material3/material3/src/commonMain/kotlin/androidx/compose/material3). As in Compose, the expressive field is the usual one with another shape and other colours, so this is a theme for `TextField` from `material_ui` and not a widget. `ConnectedTextFields` groups fields that belong together. The guidelines are at <https://m3.material.io/components/text-fields/overview>, read on 2026-12-28.

We didn't take `M3ETextField` from `material_3_expressive` 1.2.5. It has the older shape by default, and its constructor takes no `autofillHints`, so a password manager can't tell a login from a password.

### Differences

| What | Compose or the guidelines | Here | Why |
|---|---|---|---|
| Focus | Compose and the guidelines: only the cursor, and the label moves up | also a line of 2 dp around the field | ADR-0063 requires a visible focus, and a field that is only for reading may show no cursor. |
| Corners | Compose: 12 dp, a placeholder until the token is ready. Guidelines: 16 dp | 16 dp | Follows the guidelines. |
| Fill on a similar background | Guidelines: use an outlined field instead | the filled one | The colours come from the app. In Bayun the fill is close to the background, and the owner chose this look. The label inside, which is always visible, shows where the field is. |
| Space above the supporting text | Compose: 4 dp. Guidelines: 2 dp | 4 dp | It is fixed in `material_ui`, and the same as in Compose. |
| Icon at the end | Guidelines: 16 dp from the edge | 12 dp | The button around it is 48 dp wide, as in Compose. |
| Error icon | Guidelines: show one. Compose: the caller decides | the caller decides | The message under the field already says it in words. |
| Label of a wrong value under the mouse | Compose: the error colour | `onErrorContainer` | The error colour has less than 4.5:1 on the darker fill. |
| Error in connected fields | Guidelines: one line only, otherwise don't connect them | it can wrap | At 200% text even a short message needs two lines, and cutting it would hide it. |
| Reaction to a wrong value | none | the message slides in and the label shakes, as in `material_ui` | It belongs to the field of `material_ui`. |

### Parts that wait

- the outlined expressive field
- a button that clears the field
- fields next to each other in one group

## Search field

`ExpressiveSearchField` has the sizes, colours and text styles of `SearchBarTokens` in Compose, read at commit [`35e68c9`](https://github.com/androidx/androidx/tree/35e68c9/compose/material3/material3/src/commonMain/kotlin/androidx/compose/material3) on 2026-12-28. The rest is the `TextField` from `material_ui`. It searches a list on the same screen. The guidelines are at <https://m3.material.io/components/search/overview>.

We didn't take `SearchBar` from `material_ui` 1.14.0 or `M3ESearchBar` from `material_3_expressive` 1.2.5. Neither lets the app turn autofill off. In a browser, `SearchBar` then leaves a hidden button without a name, which a screen reader can find. We saw this in Chrome. For `M3ESearchBar` we only read the code.

### Differences

| What | Compose | Here | Why |
|---|---|---|---|
| Results | open in a view over the screen | the list on the same screen changes | The library already shows what the search is about. |
| Focus | the token has the secondary colour | a line of 2 dp in the primary colour | The same as in our text field. ADR-0063 requires a visible focus. |
| Shadow | the token has level 3 | none | The field lies on the screen and nothing scrolls under it. |
| Corners | always half of the height | 28 dp, half of the usual height of 56 dp | Only a field that grew with large text looks different. |
| Icon at the end | the caller decides | a button that clears the field, only when it has a text | Bayun needs nothing else there. |
| Touch outside the field | the caller decides | ends typing | On a phone the keyboard would stay over the results, and come back with the screen. |
| Name for a screen reader | the caller decides | the hint, also when the field has a text | Otherwise the field would lose its name. |

### Parts that wait

- a list of suggestions or earlier searches
- a field inside the app bar, and one that shrinks to an icon
- an avatar or other icons

## Connected buttons

`ConnectedButtons` is a port of the connected button group with one choice, read in `ButtonGroup.kt`, `ToggleButton.kt` and their tokens at commit [`3dba9d2`](https://github.com/androidx/androidx/tree/3dba9d2e51fe31cd6e23c5910284f232ad1f40cb/compose/material3/material3/src/commonMain/kotlin/androidx/compose/material3). It takes the place of the segmented button. `M3EButtonGroup` from the community package tells a screen reader about separate buttons that are selected or not, not about one choice.

### Differences

| What | Compose or the guidelines | Here | Why |
|---|---|---|---|
| Colours | filled: the others are `surfaceContainer`; tonal: the chosen one is `secondary` | the chosen one is `primary`, the others are `secondaryContainer` | The groups lie on cards and sheets, where `surfaceContainer` can't be seen. |
| Shape of a pressed button | all corners inside the group become 4 dp | the same, also for the chosen button | |
| Change of the shape | on a spring | in 200 ms | The same as in the buttons of `material_ui`. |
| Labels that don't fit | Compose: the caller decides | the buttons stand below each other, each 48 dp high | At 200% text or on a phone a label would break in the middle of a word. |
| Space beside a label | 16 dp | at least 12 dp | Three short labels fit on a phone. |
| Target | Compose: grows to 48 dp by itself | the same, so rows are 48 dp high with buttons of 40 dp | |
| Role | Compose: each button is a checkbox or a radio button, the caller decides | radio buttons with the name of the group | It's always one choice. |
| Keys | left to the system | Tab goes to the group, arrows choose | This is how radio buttons work in a browser. |
| Reduced motion | left to the system | no animation at all | ADR-0063. |

### Parts that wait

- more choices at once
- icons, a disabled button and the other four sizes

## Not ported

The navigation rail, the text field, the search field and the connected buttons are ported. This is what else M3E has, compared with `material_ui` 1.14.0 and the community package on 2026-12-28. A name in the last column only says that the package has such a widget. We haven't tried it with a keyboard, a screen reader and large text, except for the navigation bar. Before we port a component, we follow the order from ADR-0035.

| Component | In Compose | In `material_ui` | In `material_3_expressive` 1.2.5 |
|---|---|---|---|
| App bars | `MediumFlexibleTopAppBar`, `LargeFlexibleTopAppBar`, `FlexibleBottomAppBar` | [open](https://github.com/flutter/flutter/issues/184935) | `M3EAppBar` |
| Navigation bar | `ShortNavigationBar` | [open](https://github.com/flutter/flutter/issues/184942) | `M3ENavigationBar`, failed our check (ADR-0035) |
| Toolbars | `HorizontalFloatingToolbar`, `VerticalFloatingToolbar` | [open](https://github.com/flutter/flutter/issues/184949) | `M3EToolbar` |
| Button groups, except for connected ones with one choice | `ButtonGroup` | [open](https://github.com/flutter/flutter/issues/184936) | `M3EButtonGroup` |
| Split buttons | `SplitButtonLayout` | [open](https://github.com/flutter/flutter/issues/184948) | `M3ESplitButton` |
| Larger floating buttons | `MediumFloatingActionButton`, `LargeFloatingActionButton` | [open](https://github.com/flutter/flutter/issues/196411), the basic one is ready | `M3EFab` |
| Extended floating buttons | `SmallExtendedFloatingActionButton` and larger | [open](https://github.com/flutter/flutter/issues/184938) | `M3EExtendedFab` |
| Menu of a floating button | `FloatingActionButtonMenu` | [open](https://github.com/flutter/flutter/issues/184939) | `M3EFabMenu` |
| Wavy progress bar | `LinearWavyProgressIndicator` | [open](https://github.com/flutter/flutter/issues/184945) | `M3EProgressIndicator` |
| Wavy progress circle | `CircularWavyProgressIndicator` | [open](https://github.com/flutter/flutter/issues/184946) | `M3EProgressIndicator` |
| Sliders | `Slider`, `VerticalSlider` | [open](https://github.com/flutter/flutter/issues/184947) | `M3ESlider` |
| Lists | `SegmentedListItem` | [open](https://github.com/flutter/flutter/issues/196232) | `M3EListItem` |
| Menus | `DropdownMenuPopup`, `DropdownMenuGroup` | [open](https://github.com/flutter/flutter/issues/196231) | `M3EMenu` |
| Search in the app bar or over the whole screen | `AppBarWithSearch`, `ExpandedFullScreenContainedSearchBar` | [open](https://github.com/flutter/flutter/issues/198543) | `M3ESearchBar` |
| Chips | `AssistChip`, `FilterChip` and others | [open](https://github.com/flutter/flutter/issues/198542) | `M3EChip` |
| Time pickers | `TimePicker`, `TimeScroll` | [open](https://github.com/flutter/flutter/issues/197016) | `M3ETimePickerDialog` |
| Scroll fields | `ScrollField` | [open](https://github.com/flutter/flutter/issues/197015) | nothing |

`material_ui` already has the expressive colours, typography, shapes, springs, common buttons, icon buttons, basic floating button and loading indicator.

We compared its common buttons with the guidelines and with Compose on 2026-12-28. Icon buttons weren't a part of it. Heights, padding, corners and the shape of a pressed button match in all five styles and sizes, and a test in `packages/design` keeps it that way. The colours match too, except for a disabled label. We left these differences, because each is small and a port of all the buttons isn't worth it:

- The shape changes in 200 ms and not on a spring.
- A button under the mouse gets only the darker or lighter layer. In Compose it also gets a slight shadow, except for outlined and text buttons.
- The label of a disabled button has the colour `onSurface`, in Compose `onSurfaceVariant`. Both are at 38%.
- In Bayun, the labels of large and extra large buttons, which it doesn't use yet, would get the font of headings.
