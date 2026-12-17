# goodix: GT9271/GT911 touch on the Waveshare 8" panel, polling mode (kmod)

Sources are the in-tree driver of the kernel this image ships, copied out so the
vendor's no-IRQ polling and shutdown behaviour can be added without touching the
kernel tree (`CONFIG_TOUCHSCREEN_GOODIX` is not set there, so this module name
`goodix_ts` does not collide with anything).

Origin, both pinned by this SDK:

- base: `out/quectel-pi-h1/kernel/src/drivers/input/touchscreen/{goodix.c,
  goodix.h,goodix_fwupload.c}` from the meta-qcom pin in `versions.env`
  (kernel 7.2.0-qcom-next-20260826). Verbatim copy, unchanged apart from the
  hunks below.
- ported behaviour: vendor 1.7 kernel `qcom-6.6` tree,
  `drivers/input/touchscreen/goodix.c`:
  - `c77ff6bf91` (2025-05-19) and `28185a8b25`: self-managed polling instead of
    the input-core poller — a `timer_list` fires every 17 ms, schedules a work
    item that reads the report and acks it, so no IRQ line is needed.
  - `17cbb7ccce` (2026-09-08): `.shutdown` callback stops timer and work before
    the I2C adapter is torn down.

What was ported, and what was not:

| Vendor hunk | Ported? | Note |
|---|---|---|
| timer + work polling (`goodix_ts_irq_poll_timer`, `..._work_i2c_poll`) | yes | `from_timer` -> `timer_container_of` |
| polling start/stop in `goodix_{enable,disable,free,request}_irq` | yes | `del_timer` -> `timer_delete` |
| `.shutdown` stops timer/work (`del_timer_sync` -> `timer_delete_sync`) | yes | the reason this module exists |
| 7.2 `input_setup_polling` block | removed | replaced by the timer above |
| axis transform in `goodix_ts_report_touch_8b` (`800 - x` / swap) | no | the DTS node uses the standard `touchscreen-inverted-x` / `touchscreen-swapped-x-y` properties, handled by `touchscreen_parse_properties()` |
| `lcd_info` panel gate in probe, `MAX_WIDTH/HEIGHT` change | no | vendor display bring-up, unrelated to touch |

Why polling at all: the panel's touch controller has no interrupt line wired in
the vendor device tree (`interrupts-extended` commented out), so the driver must
poll. The 7.2 tree already polls through the input core, but that poller can only
be stopped from inside the input core (not exported), while this driver ships as
a module and must stop polling itself at shutdown.

Verified on hardware: see `log/2026-12-17-goodix-touch/README.txt`.
