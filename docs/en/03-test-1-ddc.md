# Test 1 — input switching over DDC without Lunar

Goal: confirm that `troca` can switch the LG ULTRAFINE's input on its own, through the same API Lunar uses. Plan in [02-improvement-plan.md](02-improvement-plan.md), item 1.

## Starting point
- Lunar imports the private functions `IOAVServiceCreateWithService`, `IOAVServiceWriteI2C` and `IOAVServiceReadI2C` (checked with `nm -u`).
- Lunar's preferences store inputs `208` (`0xD0`) and `144` (`0x90`) for the monitor. In Lunar's strings, these values appear as "DisplayPort 1 (LG specific)" and "HDMI 1 (LG specific)".

## Tool
A Swift test script (outside the repository). It:
- finds the `DCPAVServiceProxy` node with `Location = External` and calls `IOAVServiceCreateWithService`;
- writes with `IOAVServiceWriteI2C(service, 0x37, address, packet)`. The packet is `[0x80|len, 0x03, vcp, value_hi, value_lo, checksum]`, and the checksum is the XOR of `0x6E`, the address and every byte;
- reads by sending `[0x82, 0x01, vcp, checksum]`, waiting 40 ms and calling `IOAVServiceReadI2C(service, 0x37, 0x51, 12 bytes)`.

## Results (Mac mini M4 → LG ULTRAFINE over DisplayPort)

| Test | Result |
|---|---|
| Read VCP `0x10` (brightness) | `0x64` (100), max `0x64`: DDC reads work |
| Read VCP `0x60` (input, MCCS standard) | no reply |
| Read VCP `0xF4` (input, LG) | no reply |
| Write `0xF4 = 0x90`, address `0x50` | success; **monitor went to HDMI** (visually confirmed) |
| Read brightness with the monitor on HDMI | replied: DDC over DP stays active with the input inactive |
| Write `0xF4 = 0xD0`, address `0x50` | success; **monitor went back to DP** (visually confirmed) |
| macOS during the switch | the LG stays "Online" the whole time: macOS doesn't notice the input change |

## Conclusions
- Native switching works. On the LG the command is VCP `0xF4` at address `0x50`; the codes are `0xD0` (DP1) and `0x90` (HDMI1).
- The LG doesn't report the current input, so the "learn input" from the plan doesn't work on it. The values stay configurable.
- Since macOS doesn't notice the switch, the app can't confirm it happened: it trusts the write's return value.
