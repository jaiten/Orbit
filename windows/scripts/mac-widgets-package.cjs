const fs = require("node:fs/promises");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const { Arch } = require("electron-builder");

const entitlements = path.resolve(__dirname, "../../macos/Widgets/OrbitWidgets.entitlements");
// Voice capture's helper listens to the microphone, outside the widgets' sandbox.
const speechEntitlements = path.resolve(__dirname, "../../macos/Speech/OrbitSpeech.entitlements");

exports.afterPack = async ({ electronPlatformName, arch, appOutDir, packager }) => {
  const products = process.env.ORBIT_WIDGET_PRODUCTS;
  // Electron calls this once per slice and once for the merged app. Embed the universal extension
  // and helper after the merge, so the same nested executable isn't copied into both slices.
  if (!products || electronPlatformName !== "darwin" || arch !== Arch.universal) return;
  const contents = path.join(appOutDir, packager.appInfo.productFilename + ".app", "Contents");
  for (const [name, folder] of [
    ["OrbitWidgets.appex", "PlugIns"],
    ["OrbitWidgetBridge", "Helpers"],
    ["OrbitSpeech", "Helpers"],
  ]) {
    const destination = path.join(contents, folder);
    await fs.mkdir(destination, { recursive: true });
    execFileSync("/usr/bin/ditto", [path.join(products, name), path.join(destination, name)]);
  }
  const appInfo = path.join(contents, "Info.plist");
  const widgetInfo = path.join(contents, "PlugIns/OrbitWidgets.appex/Contents/Info.plist");
  for (const key of ["CFBundleShortVersionString", "CFBundleVersion"]) {
    const value = execFileSync("/usr/libexec/PlistBuddy", ["-c", `Print :${key}`, appInfo], {
      encoding: "utf8",
    }).trim();
    execFileSync("/usr/libexec/PlistBuddy", ["-c", `Set :${key} ${value}`, widgetInfo]);
  }
};

exports.sign = async (options) => {
  const { signAsync } = require("@electron/osx-sign");
  const extension = path.join(options.app, "Contents/PlugIns/OrbitWidgets.appex");
  const bridge = path.join(options.app, "Contents/Helpers/OrbitWidgetBridge");
  const speech = path.join(options.app, "Contents/Helpers/OrbitSpeech");
  const adHoc = options.identity === "-";
  const signArgs = [
    "--force",
    "--sign",
    options.identity,
    "--options",
    "runtime",
    "--entitlements",
    entitlements,
    adHoc ? "--timestamp=none" : "--timestamp",
  ];
  if (options.keychain) signArgs.push("--keychain", options.keychain);
  for (const file of [extension, bridge]) execFileSync("/usr/bin/codesign", [...signArgs, file]);
  const speechArgs = signArgs.map((arg) => (arg === entitlements ? speechEntitlements : arg));
  execFileSync("/usr/bin/codesign", [...speechArgs, "--identifier", "com.orbit.planner.speech", speech]);
  await signAsync({
    ...options,
    ignore: (file) => file === bridge || file === speech || options.ignore?.(file),
    identityValidation: !adHoc,
  });
};
