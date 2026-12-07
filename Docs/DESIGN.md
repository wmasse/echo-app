# Design: "Liner Notes" × "Gallery" (chosen 2026-12-07)

The product is called **Echo**. All user-facing copy says "Echo" (internal identifiers such as
`SpotifriendKit`, bundle IDs and the `spotifriend://` scheme stay for now).

The look of a well-made record sleeve: the music and the people are the page; the controls are printed into it.
Everything below is implemented as tokens and components in `SFDesign` — use them, don't restyle.

## The hybrid the user chose (A + B)

Keep A's foundation — warm light ground, tint only on interactive things, serif for human moments, no boxed
buttons in content — and bring in B's art-forward energy:

1. **Art hero on "about one thing" pages** (friend profile, mix detail, pick detail): a full-bleed artwork
   hero about 45% of the screen (friend: their latest or most-loved pick; mix: bridge-song art or a 2×2 mosaic).
   A bottom scrim darkens into the art; over it in white: avatar + eyebrow ("LATEST · WHEN THE SUN HITS"),
   a big heavy name (40pt, -1 tracking), and the serif taste line. The hero's actions sit together on **one
   translucent glass strip** (`.glassEffect()` / `.ultraThinMaterial` capsule) as white words — Send a song ·
   Make her a mix · Blend · ••• — never separate pills. Below the hero the page returns to the warm ground.
2. **Collections default to an art grid**: picks and mixes show as a grid (3 columns on iPhone, adaptive
   ~140pt on Mac), 12pt continuous corners, title + one status word under each tile, a small status dot on the
   art (new = accent, loved = loved colour). A "Grid · List" word toggle switches to A-style rows.
3. **Dark mode leans B**: near-black ground; the artwork carries the colour.
4. Stats, notes, section headers, the Up Next deck and everything else stay A.

See the "A + B" artboard on the design canvas.

## Principles, and the research behind them

1. **Content is the control.** Artwork, friend names and rows are what you tap. Use `.buttonStyle(.tactile)`
   on whole rows/tiles and `.buttonStyle(.inline)` for actions. Avoid filled/bordered capsules except for the
   single primary action of a sheet (and even then, `.inline(prominent: true)`).
2. **But never hide that something is tappable.** NN/g's eyetracking study found weak clickability signifiers
   cost ~22% more viewing time and ~25% more fixations; switching flat → visible buttons once raised clicks a lot.
   So embedded controls keep signifiers that don't look like boxes:
   - **Tint is reserved for interactive things.** `Theme.accent` appears only on things you can act on.
     Never on decorative text or headings.
   - **Consistent placement**: actions sit at the trailing end of a section header or row.
   - **Hover reveals** (Mac/iPad pointer): a soft fill appears under `.inline` and `.tactile` controls.
   - **Chevrons and "See all" words** for navigation; SF Symbols with labels for verbs.
   - **Press feedback** on everything: sink + dim (`Theme.Motion.press`), and haptics on iPhone.
   - Hit targets stay ≥ 44pt (HIG) even when the visible glyph is smaller.
3. **First impressions are made in ~50 ms on complexity and familiarity.** Tuch et al. (2012) and Reinecke et
   al. (2013): low visual complexity and *prototypical* layouts win, and appeal carries over to perceived
   usability and trust (the aesthetic–usability effect). So: standard tab bar on iPhone, sidebar on Mac, one
   accent, lots of air, one idea per section, no ornament.
4. **Curves over corners.** Bar & Neta (2006/2007): people prefer curved contours; sharp angles read as faintly
   threatening. Continuous corner radii everywhere, circular avatars, soft art glows.
5. **Glass only for the navigation layer.** Apple's Liquid Glass guidance: glass forms a functional layer for
   controls and navigation that floats above content; overusing it on custom controls distracts from content.
   Tab bar, toolbars, the now-playing accessory, the Mac menu bar panel. Content sits on plain `Theme.ground`.
6. **The page takes the colour of what it's about.** A friend's profile is washed in their colour; a mix or a
   pick in its artwork colour (`AmbientBackground`). Low intensity so text keeps 4.5:1 contrast.
7. **Springs, not timers.** Fluid interfaces are responsive, interruptible and redirectable. `smooth` (no
   bounce) for layout/navigation, `press` for feedback, `delight` (a little overshoot) only for moments of joy:
   loving a song, a mix finishing, a friend joining.
8. **Editorial type for human moments.** System sans for UI; New York serif (`Theme.Typography.editorial`,
   `.quote`) for a friend's note, a mix title, a taste headline — the bits that are people talking.

## Tokens (SFDesign/Theme.swift)

- Ground `#F6F4F0` / `#0C0C0E`, raised `#FFFFFF` / `#17171A`, ink with 62% / 42% secondary/tertiary.
- Accent: ember `#D9541E` / `#FF7A45` (interactive only). Loved: `#E0335A` / `#FF5C7F`.
- 12 friend colours at matched lightness (`Theme.friendColor(i)`).
- Space: 4pt grid (4, 8, 12, 16, 20, 24, 32, 48); page margin 20 (iOS) / 28 (Mac).
- Radius: art 10, large art 18, card 22, sheet 30 — always `.continuous`.

## Components

`InlineActionStyle` (`.inline`), `TactileStyle` (`.tactile`), `GlyphToggle`, `SectionHeader`, `ArtworkView`
(with `glow`), `FriendAvatar`, `AvatarStack`, `AmbientBackground`, `EchoRings` (the Echo mark / building
state), `Haptics`, `.surface()` and `.pageBackground()`.

## Do / don't

- Do: big artwork, real names, the friend's own words in serif, one clear next action per screen.
- Do: empty states that teach ("Paste a group chat and we'll find every song in it").
- Don't: bordered buttons in content, cards inside cards, gradients behind text, emoji as UI icons,
  more than one accent, grey text under 4.5:1 contrast.
- Accessibility: Dynamic Type everywhere (use the semantic fonts), VoiceOver labels on glyph-only controls,
  Reduce Motion → replace springs with fades (`@Environment(\.accessibilityReduceMotion)`).
