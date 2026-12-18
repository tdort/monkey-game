extends RefCounted
## Address of the Monkey Game server (the program in the private
## monkey-game-gs repo). Use wss:// for an address behind Cloudflare,
## e.g. "wss://monkey.yourdomain.com", or ws://192.168.x.x:8080 on your Wi-Fi.
##
## GitHub Actions replaces this line when the repository variable SERVER_URL
## is set (Settings -> Secrets and variables -> Actions -> Variables).
const URL := ""
