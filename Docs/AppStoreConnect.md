# App Store Connect: what to enter

Prepared 2026-12-12 for version 1.0. Copy each value into the field of the same name.

## 0. Create the app (Apps → + → New App)
| Field | Value |
|---|---|
| Platforms | iOS |
| Name | Lucas in the Wind *(if taken: "Lucas in the Wind: Slope Wind")* |
| Primary Language | English (Canada) |
| Bundle ID | Max-Leclercq.LucasInTheWind |
| SKU | LUCASINTHEWIND-001 |
| User Access | Full Access |

## 1. TestFlight

### Test Information (TestFlight → Test Information)
| Field | Value |
|---|---|
| Beta App Description | Lucas in the Wind colours the terrain by whether the wind blows up, down or across each slope, hour by hour, from four weather models, for snowkiting in BC and Alberta. Tap the map for a multi-model chart and kite windows. |
| Feedback Email | *(your email)* |
| Marketing URL | https://github.com/maximou100/LucasInTheWind |
| Privacy Policy URL | https://github.com/maximou100/LucasInTheWind/blob/master/PRIVACY.md |

### Beta App Review Information (needed for external testers only)
| Field | Value |
|---|---|
| First / Last name | Max / Leclercq |
| Phone, Email | *(yours)* |
| Sign-in required | No |
| Review Notes | No account needed. Open the app, accept or skip location, and the map loads the Bow Summit region (Banff National Park) with slope-wind colours. Drag the time slider to change the hour, switch models at the top, and tap any slope for the forecast chart. The AI briefing needs an Apple Intelligence device; elsewhere a plain summary is shown. Weather data comes from the public Open-Meteo API, so the device needs internet. |

### What to Test (per build)
> First build. Please try: the slope colours on the map in the mountains (orange = wind blowing upslope, blue = downslope); changing the hour and the model; tapping a slope for the chart and kite windows; the Spots list and favourites; the Lock Screen and Home Screen widget; Settings → iCloud Backup. Tell me if anything doesn't load, looks wrong, or is hard to read.

### Groups
- **Internal testing** (you and team members, no review): create a group, add yourself, select the build. Available as soon as processing ends.
- **External testing** (family and friends by email or public link): create a group, add the build. The first build goes through Beta App Review (usually under a day). A public link is optional.

### Export compliance
Already answered in the build (ITSAppUsesNonExemptEncryption = NO): no question appears.

## 2. App Store submission

### App Information
| Field | Value |
|---|---|
| Subtitle | Slope wind for snowkiting |
| Category | Primary: Weather · Secondary: Sports |
| Content Rights | "Yes, it contains, shows or accesses third-party content, and I have the necessary rights." (Open-Meteo, ECCC, ECMWF CC BY 4.0; Terrain Tiles; OpenFreeMap/OSM ODbL; credited in the app) |
| Age Rating | Answer **None / No** to every question (no violence, gambling, user content, messaging, ads, unrestricted web, medical content). Expected result: **4+** |
| License Agreement | Apple's standard EULA |

### Pricing and Availability
| Field | Value |
|---|---|
| Price | Free *(must stay free and ad-free for Open-Meteo's free tier)* |
| Availability | Canada (and the US if you like). If you add EU countries you must declare a **Digital Services Act** trader status: a free personal app with no monetisation can declare "not a trader". |

### App Privacy (Privacy Policy and Data Types)
| Field | Value |
|---|---|
| Privacy Policy URL | https://github.com/maximou100/LucasInTheWind/blob/master/PRIVACY.md |
| Data collection | **"No, we do not collect data from this app."** → label *Data Not Collected* |

Why that's accurate: you run no server. Forecast requests send only a map area to Open-Meteo, AWS and OpenFreeMap to answer that request in real time. Location is used on the device. iCloud backup goes to the user's own iCloud, which you can't read. The privacy manifest in the app says the same (no tracking, no collected data).

### Version 1.0 (Prepare for Submission)
**Promotional Text** (170 max):
> See where the wind blows up the slopes before you go. Hour-by-hour slope-wind maps from four weather models for snowkiting in BC and Alberta.

**Description** (4,000 max):
> Lucas in the Wind shows, hour by hour, whether the wind blows up, down or across each slope of the mountains, so snowkiters and kite-skiers can find the slopes where the wind helps.
>
> • Slope-wind map: the terrain is coloured orange where the wind blows upslope and blue where it blows downslope, or by cross-slope direction in Cross mode, at about 24 m resolution.
> • Four weather models: HRDPS, RDPS, GDPS and ECMWF, with a time slider for the coming days.
> • Tap any slope for a multi-model chart of upslope wind, gusts, the kite windows that match your filter, and how much the models agree.
> • Kite filter: set your wind range, slope angles and angle off upslope.
> • 80 snowkiting spots in BC and Alberta, your own pins, favourites and search.
> • Offline regions for trips without coverage.
> • Widget, Siri and Shortcuts, and notifications when a kite window opens at a favourite spot.
> • On-device AI briefings with Apple Intelligence: the AI only words facts computed from the forecast, and every number is checked.
> • iCloud backup of your spots and settings. No account, no ads, no tracking.
>
> Weather data by Open-Meteo.com (CC BY 4.0) from Environment and Climate Change Canada and ECMWF. Terrain: Mapzen / AWS Terrain Tiles. Map: OpenFreeMap, © OpenStreetMap contributors.
>
> Important: modelled wind is not an avalanche forecast or a safety assessment. Models are often wrong in complex terrain. Check avalanche.ca and conditions on site.

**Keywords** (100 max; this is 99):
> snowkite,snowkiting,kite,wind,slope,upslope,backcountry,ski,forecast,HRDPS,ECMWF,Rockies,Alberta,BC

| Field | Value |
|---|---|
| Support URL | https://github.com/maximou100/LucasInTheWind/issues |
| Marketing URL | https://github.com/maximou100/LucasInTheWind |
| Version | 1.0 |
| Copyright | 2026 Max Leclercq |
| Routing App Coverage File | none |

### Screenshots
- Required: **iPhone 6.9"** (1320 × 2868 portrait). Take them in the *iPhone 18 Pro Max* simulator (⌘S saves a PNG), 3 to 10 images. Suggested: the coloured map; the time slider in Cross mode; the point sheet chart with kite windows; the Spots list; the widget; Settings → How It Works.
- iPad: none (the app is iPhone-only).
- App Preview video: optional.

### Build
Pick build **1.0 (1)** (or later) after it finishes processing.

### App Review Information
| Field | Value |
|---|---|
| Sign-in required | No |
| Contact | Max Leclercq, *(phone)*, *(email)* |
| Notes | Same as the TestFlight review notes above, plus: "The app is free with no ads or purchases. All data comes from public open-data services, credited in Settings → About the data." |
| Attachment | none |

### Version Release
Manually release this version (recommended for the first release).

### Accessibility Nutrition Labels (optional)
Declare only what you've tested on a device: **Dark Interface** (supported), **Larger Text** (checked by the UI audits). Leave VoiceOver and the others undeclared until you've tried them end to end.

## Before each new upload
Increase the build number (Xcode target → General → Build), archive, then Organizer → Distribute App → TestFlight & App Store.
