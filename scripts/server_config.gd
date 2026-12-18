extends RefCounted
## Address of the Monkey Game server (the program in the private
## monkey-game-gs repo). Use wss:// for an address behind Cloudflare,
## e.g. "wss://monkey.yourdomain.com", or ws://192.168.x.x:8080 on your Wi-Fi.
##
## GitHub Actions replaces this line when the repository variable SERVER_URL
## is set (Settings -> Secrets and variables -> Actions -> Variables).
const URL := ""

## Where the game downloads the accessory drop list (served by the
## monkey-game-gs server's API port, or any web host).
## GitHub Actions replaces this line when the repository variable
## ACCESSORIES_URL is set.
const ACCESSORIES_URL := "https://api.monkeygame.cc.cd/v1/accessoriesdropdata.json"
