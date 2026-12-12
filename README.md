# Lucas in the Wind

An iPhone app that colours the terrain by whether the wind blows **up, down or across each slope**, hour by hour, for snowkiting and kite-skiing in British Columbia and Alberta.

- Four weather models (HRDPS, RDPS, GDPS, ECMWF) from Open-Meteo, on 24 m terrain.
- Tap anywhere for a multi-model chart, kite windows and model agreement.
- Spots, favourites, offline regions, a widget, Siri and Shortcuts, kite-window notifications.
- On-device AI briefings (Apple Intelligence) that only phrase computed facts.
- No account, no server, no tracking.

> Modelled wind is not an avalanche forecast or a safety assessment. Check avalanche.ca and conditions on site.

## Support
Questions and bug reports: [open an issue](https://github.com/maximou100/LucasInTheWind/issues).

## Privacy
See [PRIVACY.md](PRIVACY.md).

## Licence
Code: MIT ([LICENSE](LICENSE)). Data keeps its own licences ([DATA-NOTICE.md](DATA-NOTICE.md)).

## Building
Xcode 27, iOS 27. `xcodebuild test -scheme LucasInTheWind -destination 'platform=iOS Simulator,name=iPhone 18 Pro'`. The `-UseFixtures YES` launch argument runs the app on bundled data with no network.
