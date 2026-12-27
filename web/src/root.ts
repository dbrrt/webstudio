/** Files sit at the site root. App pages live one folder down. */
export function root(): string {
  return /\/(?:layers|paths|sound|film|fig|texture)(?:\/|\/index\.html)?$/.test(location.pathname) ? "../" : "./";
}

export const asset = (name: string) => root() + name;
