# ADR-0071 — Mods paint with the host's theme keys, so they follow the person's theme

**Status**: accepted
**Date**: 2026-12-12
**Sprint / task**: `S019_PostS18 / S019.T031_ModsFollowHostTheme`
**Supersedes**: `ADR-0043` clause 1 and its note of 2026-11-07; the palettes named in `ADR-0044` clause 3 and `ADR-0046` clause 1.

## Context

On 2026-12-12 the human asked that agent-watch, task-compass and switchboard match whatever theme the person runs in Claude Code, so the mods look like part of the app. They also asked that ai-toolbox, a public repository, stop tying its mods to one organisation's design system. Since `ADR-0043`, every mod paints SIGMAorbital's exact hex in two variants and picks one by reading the host's `theme` row. A custom theme never recolours a mod, and the desktop app's light/dark switch never reaches it (`B-072`).

A probe mod, run on 2026-12-12 in the desktop app on Claude Code 2.1.345, drew every named theme key beside a fixed `#00ffff`:

- With the app switched between light and dark, every key followed the switch. The `theme` row read `dark` throughout, and the fixed hex never changed. On 2.1.318, `B-072`'s probe saw keys stay put; that has changed since.
- With a palette set by a mod through `$.theme.set`, `text`, `inactive`, `subtle`, `suggestion`, `ide`, `remember`, `permission`, `success`, `planMode`, `warning`, `error` and `promptBorder` took the palette's colours. `claude`, `merged` and `autoAccept` stayed fixed.
- On the desktop, `inactive` and `subtle` draw the same grey, and `suggestion`, `ide`, `remember` and `permission` draw the same accent.

The terminal was not probed. The engine's types say a named key there "follows the person's theme" (the `/theme` setting and custom themes).

## Decision

1. **A mod paints with the host's theme keys, never hex**, in every `Box` and `Text` it draws. The mapping from the old roles:

   | Role | Theme key |
   |---|---|
   | primary text, values, done (`ADR-0046`) | `text` |
   | body, secondary text | `inactive` |
   | labels, units, times | `subtle`, with `dimColor` where it must step below `inactive` |
   | accent, running, nominal | `suggestion` |
   | caution, blocked, review | `warning` |
   | critical, failed | `error` |
   | a positive delta | `success` |
   | rules, frames, controls | `promptBorder` |

   `claude` and `autoAccept` are not used, because they keep the host's own colour whatever the theme. `merged` is used only as a data series or identity tone, never for a state.
2. **No mod reads the theme.** `syncTheme`, `watchTheme`, the `$.store` pin and the commands' `theme dark|light|auto` argument go: the surface resolves each key itself, so nothing is left to read. `B-072` closes with this decision.
3. **The shared module carries no brand.** `mods/_template/claude/hooks/sigma.tsx` becomes `design.tsx`, under the same rule of one owner and byte-identical copies (`ADR-0043` clause 2, `ADR-0053`). SIGMAorbital's name, its token names and its sources leave the mods' code, tests and READMEs. The layout primitives (panels, rules, frames, badges, meters, stats) stay, because they carry structure, not brand.
4. **Colour keeps its meaning.** `ADR-0043` clause 3 (glyph is identity, colour is state) and `ADR-0046` clause 1 stand, read through the table above. agent-watch's ownership tones (`ADR-0044` clause 3) become `suggestion` for this session, then `success`, `merged`, `text` and `inactive`.
5. **Inside an `Svg`, a key cannot reach.** An `Svg` source is a string of raw colours. Before agent-watch's sunburst changes, the task checks whether `currentColor` takes the colour of the element around it. If it does not, the task stops and asks; this ADR does not choose the fallback.

## Alternatives considered

- **Keep SIGMAorbital and add a third theme for custom palettes, read by hooking `theme.set`.** A mod can hear another mod's `theme.set` and read its palette. But the palette comes as about 100 primitive shades (`gray-50`, `role-accent-250`), so mapping it is fragile. It still would not follow the terminal's `/theme`, and it keeps the brand in a public repository.
- **Keep the hex palettes and fix only the light/dark switch.** The switch still gives a mod no signal. The keys are the only route that follows it, and they bring custom themes with them.
- **Let each mod choose its own approach.** That brings back the drift `ADR-0043` clause 2 removed.

## Consequences

- The mods follow light, dark, the desktop switch, a theme a mod sets and, per the types, the terminal's theme, with no code that reads the theme.
- The hierarchy loses a step: two greys, plus `dimColor`, stand where SIGMAorbital had four. There is no true cyan; the accent is whatever the theme makes `suggestion`, which is orange in the stock theme.
- Exact brand colours are no longer possible in a mod. A person who wants them sets a theme, and every mod follows it.
- Tests can no longer compare hex. They compare theme keys.
- The OpenCode port already paints from `theme.current` and is unchanged. The Codex bundle draws no colour.
