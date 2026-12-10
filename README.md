# High Roller

Poker night on your phones: Texas Hold'em, 5 Card Draw, Blackjack and Roulette, up to 16 players.
One phone hosts and is the authority; everyone else just joins.

- `HighRoller/` is the iPhone app (Xcode project). It wraps `HighRoller/HighRoller/index.html` and adds nearby play over Wi-Fi/Bluetooth.
- `relay/` is a Cloudflare Worker that passes messages for online room-code play and serves the same game page to any browser.
  Invite links look like `https://mattslote.com/highroller/ABCD`.

The whole game is one file, `index.html`. Keep the two copies identical:
`HighRoller/HighRoller/index.html` (app) and `relay/public/index.html` (web). `./sync.sh` copies the app's copy to the web one.

## Deploy the relay

    cd relay
    npm install
    npx wrangler login
    npx wrangler deploy

To serve it at mattslote.com/highroller, the domain has to be on the same Cloudflare account; then uncomment the
`routes` line in `relay/wrangler.toml` and deploy again. Cloudflare can also deploy automatically from this repo
(Workers & Pages, Connect to Git, root directory `relay`).

## Build the app

Open `HighRoller/HighRoller.xcodeproj` in Xcode and run on your phone (set your own signing team).
