const fs = require("node:fs");
const path = require("node:path");

const googleClientSecret = process.env.GOOGLE_CLIENT_SECRET?.trim();
if (!googleClientSecret) throw Error("Set GOOGLE_CLIENT_SECRET before packaging a release.");

const file = path.resolve(__dirname, "../config.json");
const config = JSON.parse(fs.readFileSync(file, "utf8"));
config.googleClientSecret = googleClientSecret;
fs.writeFileSync(file, JSON.stringify(config, null, 2) + "\n");
