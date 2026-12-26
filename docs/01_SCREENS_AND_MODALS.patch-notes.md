# Edits to apply to 01_SCREENS_AND_MODALS.md

The original 01 file was not supplied, so these are replacement passages, not
an edited copy. Search 01 for "beside", "next to", "$7.99" and "shield_rig".

## Active Run: stimulus card

> The stimulus card shows one shape in one stimulus colour with the direction
> arrow **inside** the shape. The arrow is `#E8F6FF` with a `#05070A` outline
> on every fill colour. It never sits beside the shape. Geometry is locked in
> `06_ART_ASSET_BRIEF.md` §3.

## System Rig: Director's Access

> The price shown is the localized string fetched from Play at runtime. The
> Play Console anchor for `directors_access` is $14.99. No store price is
> hardcoded. If the price query fails, hide the price and disable purchase.
> Legacy Godot buyers, who paid $7.99, regain the entitlement through
> **Restore purchases**; $7.99 is never displayed or offered.

## System Rig: theme selector

> Each theme uses `assets/swatches/swatch_<theme>.png`, clipped to a circle.

## Roster

> Avatars and roster cards use `op_0X.png`. When any modular layer is equipped,
> switch to `op_0X_base.png` and draw outfit, rig, then visor over it.
