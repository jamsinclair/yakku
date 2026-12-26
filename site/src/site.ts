export const repo = "https://github.com/jamsinclair/yakku";

/** The release that the site downloads. Change it once the new release has its DMG on GitHub. */
export const version = "0.1.1";

/** Set to false to show the steps to build Yakku instead of a download. */
export const released = true;

export const getIt = released
  ? { label: "Download for Mac", href: `${repo}/releases/download/v${version}/Yakku-${version}.dmg` }
  : { label: "Get it on GitHub", href: `${repo}#get-started` };
