# WCD RX playback: possible paths for ch1 loss / ch0 duplication

1. **Channel map sent to APM is the only place stereo layout is declared.**
   `q6apm_dai.c` prepare sets `cfg.num_channels = runtime->channels` and calls
   `audioreach_set_default_channel_mapping(cfg.channel_map, runtime->channels)`
   (1ch -> FL; 2ch -> FL,FR; 4ch -> FL,FR,LS,RS; other counts leave map zeroed).
   Any mismatch between `runtime->channels` and the PCM hw_params used later
   (e.g. hw_params channel max vs actual, or `cfg` not refilled) can leave
   channel_map[1] = 0/unset, so the decoder/downmixer places FL on both outputs.

2. **q6apm-lpass-dais.c takes `channels` from the interval max, not params.**
   `q6dma_hw_params` / `q6hdmi_hw_params` use
   `hw_param_interval_c(..., CHANNELS)->max` instead of `params_channels(params)`.
   If the constraint interval is 2 while the stream is forced/opened 2ch with
   narrower actual params, channel_map/num_channels can disagree with the
   media format block, producing FL-only mapping duplicated to both Rx outputs.

3. **audioreach.c MFC/media-format packing uses `num_channels` for both the
   payload size and channel_mapping loop** (`APM_MFC_CFG_PSIZE(media_format,
   num_channels)`, `for (i = 0; i < num_channels; i++)`). If that variable is
   not exactly the PCM channel count from `cfg`, the FR entry can be omitted or
   a zero mapping copied; APM then duplicates the only mapped channel (FL).

4. **Macro interpolator routing ignores per-channel identity.**
   `lpass-rx-macro.c` `rx_macro_hw_params` only sets the sample rate; it loops
   active ports and matches interpolator MUX inputs by port number only
   (`inp*_sel == port + INTn_1_INP_SEL_RX0`). There is no code here that
   verifies channel 0/1 land on separate Rx interpolator paths. If both DMA
   channels resolve to the same port/active_ch_mask bit (or only one port bit is
   set), both stereo channels are driven from a single interpolator input, so
   the same channel (FL) reaches both outputs.

Likely primary suspect: channel_map/num_channels consistency at the
`audioreach_set_default_channel_mapping` -> `audioreach_...media_format` handoff,
with interpolator port routing as the hardware-side secondary check. Unverified
by build/device (narrow read-only task).
