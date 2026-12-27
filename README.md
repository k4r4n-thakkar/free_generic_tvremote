# Free TV Remote

A free iOS TV remote for compatible webOS, Samsung, and Roku TVs. It talks to the TV on your local Wi-Fi. There is no account, no ads, and no cloud service.

## What you can do

- Scan the local network for TVs, or add a TV by IP
- Pair with webOS and Samsung TVs by accepting the prompt on the TV
- Control Roku TVs over the local External Control Protocol
- Power, volume, mute, channels, D-pad, Home/Back, media keys, number pad
- Launch apps, switch inputs, and type text
- Use the pointer touchpad on webOS and Samsung TVs
- Try **Demo Living Room TV** with no hardware

## Requirements

- A Mac with Xcode 16 or newer
- A compatible webOS, Samsung Tizen, or Roku TV on the same Wi-Fi as the phone
- For Simulator testing: an iPhone simulator

## Run on the iPhone Simulator

1. Open `TVRemote.xcodeproj` in Xcode.
2. Choose an iPhone simulator, such as **iPhone 16**.
3. Press Run.

Demo Living Room TV is always available so you can tap every remote button without a physical television.

On first launch, allow Local Network access if iOS asks. Tap **Scan for TVs** if the list is empty.

### Test a TV protocol without hardware

webOS mock:

```bash
python3 Tools/mock_lg_tv.py
```

Samsung mock:

```bash
python3 Tools/mock_samsung_tv.py
```

Roku mock:

```bash
python3 Tools/mock_roku_tv.py
```

Then in the Simulator, tap **Add IP**, choose the matching TV type, and enter `127.0.0.1`.

## Use with a real TV

1. Turn the TV on and connect the iPhone (or Simulator Mac) to the same Wi-Fi.
2. Open the app and allow Local Network access.
3. Tap **Scan for TVs**, or add the TV IP from the TV’s network settings.
4. On webOS or Samsung, accept the pairing prompt on the TV.
5. On Roku, enable **Settings → System → Advanced system settings → Control by mobile apps**.
6. For power-on from standby, enable the TV’s mobile power-on or Wake-on-LAN option.
7. After the first successful connection, opening the app reconnects to that TV automatically. If the TV is briefly unreachable, the app retries on its own.

## Support pages

Public privacy and support pages live in `docs/privacy-policy.html` and `docs/support.html`.

- Privacy policy: https://free-tv-remote.pages.dev/privacy-policy
- Support: https://free-tv-remote.pages.dev/support

App Store listing copy, review notes, and the submission checklist are in `docs/app-store.md`.

## Notes

- This app is independent and is not affiliated with any television manufacturer.
- TV control uses local smart-TV remote protocols. Firmware updates can change pairing behavior.
