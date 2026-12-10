# High Roller (standalone app)

A separate iPhone app, not part of Game Cabinet. Texas Hold'em, 5 Card Draw, Blackjack and Roulette for up to 16 phones, played nearby over Wi-Fi/Bluetooth (no internet).

## Run it
1. Open `HighRoller.xcodeproj` in Xcode.
2. Select the HighRoller target > Signing & Capabilities > pick your Team. (Bundle ID is `com.12acrefilms.highroller`; change it if Xcode complains.)
3. Choose your iPhone and Run. Deployment target is iOS 15, so it runs on the iPhone 6s.
4. On every phone, allow the Local Network prompt the first time.

## Playing
- One phone taps **Host a table**. Everyone else taps **Join a table** and picks the host.
- The host sets buy-in, blinds, rebuys, bounty, etc., then taps Start. Friends can join the lobby until then.
- **Leave** (tiny button, top left) returns to the start screen.
- "Play solo against bots" is a one-phone table with bots.

## What is in here
- `index.html` is the whole game. To update it, replace this file (keep the name).
- `Coop.swift` is the nearby-phones bridge (MultipeerConnectivity) that gives the game `window.Coop`.
- `ContentView.swift` has the start / join screens and the web view.

Note: the project was generated without being compiled, so if Xcode shows a build error, send it over.
