# WirePlumber analog profile policy fix (2026-12-22)

File changed: `boards/quectel-pi-h1/rootfs/etc/wireplumber/scripts/quectel-profile.lua`

## Exact behavior

- Tracks the `[Out] Headphones` `EnumRoute` `available` value per device
  (keyed by `object.id`, falling back to `device.name`; the target board has one
  `alsa_card.platform-sound`). The first observation counts as a change even
  when the value is `nil`.
- Hook `device/quectel-select-profile-on-route` only pushes `select-profile`
  when that tracked availability value differs from the previous value. On a
  change it records the new value, sets a per-device boolean pending flag, and
  pushes `select-profile`.
- Hook `device/quectel-select-profile` (still `after device/find-best-profile`,
  `before device/apply-profile`) now returns immediately for every
  `select-profile` event that does not have the pending flag set. When pending
  is set, it clears the flag, reads current headphone availability, and selects
  the available profile matching `Headphones` if `available == "yes"`, else
  `Line Out`, keeping the existing `Selecting profile ... Headphones
  available=...` log line.
- Result: stored/user profile choices and manual profile switches such as
  selecting Line Out (profile 2) while headphones are present are no longer
  forced back to Headphones, because no `EnumRoute` availability change occurs
  and the pending flag stays false. Jack insert/remove changes still push
  `select-profile` and force the matching Headphones/Line Out profile.

## Checks run

- `luaL_loadfilex` via `liblua5.3.so.0`: `rc = 0` (`LUA_SYNTAX_OK`).
- No board runtime test or build performed in this task.

## Manual verification on board

1. Install the updated rootfs script and restart WirePlumber (or reboot).
2. With the analog card idle, confirm the first `EnumRoute` update still
   selects a profile (one `Selecting profile ...` line in WirePlumber logs).
3. With headphones present (`[Out] Headphones` availability `yes`), manually
   select the Line Out profile (`wpctl set-profile <device-id> 2` or the GNOME
   profile control). Confirm the profile stays Line Out and no new
   `Selecting profile '...Headphones...'` line appears; repeated `EnumRoute`
   updates with unchanged availability must not push `select-profile`.
4. Unplug/replug headphones. Confirm exactly one profile override per actual
   availability transition: `available == "yes"` selects Headphones,
   `available != "yes"` selects Line Out, with the corresponding
   `Selecting profile ...` log line.
5. Restart WirePlumber with a stored user profile (e.g. Line Out with jack
   present) and confirm the stored/user `select-profile` event is skipped by
   this hook (no override unless a jack availability change occurs).
