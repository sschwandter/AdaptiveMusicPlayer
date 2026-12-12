# Hardware ordering checks · issue #46

## Controlled timing tests

The eight cases in `HardwareOrderingTests` use a simulated output and delayed information provider. They exercise the real rate manager, playback engine synchronization and monitor ordering.

- Release an older read after a later notification or poll. The latest output remains visible, including when the latest result is a disconnect.
- Start at 44.1 kHz, accept a 96 kHz write and cancel the requesting track. Ask for 44.1 kHz again while the first write is still pending. After the simulated device applies 96 kHz, the manager requests 44.1 kHz and verifies it.
- Replace the default output while a write settles. Verify one request on the new device.
- Force timeout and refusal independently. Playback startup can fall back to the observed 44.1 kHz and a subsequent 48 kHz request succeeds.

## Hardware observation

On 12 December 2026, macOS 26.7.3 reported a 16-channel USB default output. A read-only probe compiled from the changed manager and rate support sources queried both device information and current rate three times, 150 ms apart. All six readings were 48 kHz. The advertised rates were 32, 44.1, 48, 88.2, 96, 176.4 and 192 kHz.

No live rate changes or audio playback were performed. The physical query verifies the Core Audio adapter. Switch timing and output changes were tested with controlled doubles.

## Remaining hardware checks

During a dedicated listening session, alternate short 44.1 and 96 kHz files while startup is pending. Compare the final track and banner with the device readout. Repeat while changing the default output. Record the device, driver and settling time, then restore the starting route and rate.

The manager waits up to 750 ms per accepted write with 50 ms polling. A driver could still change rate after that bound. The monitor reports the observed rate through notifications and the five-second playing poll. There is no continuous loop forcing the device back to a requested rate.
