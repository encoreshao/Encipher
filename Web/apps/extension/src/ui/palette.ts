export const VAULT_COLORS = ["#0070E3", "#5957D6", "#A647D6", "#E0245E", "#D93026", "#D66B00", "#1A8FA6", "#248A3D", "#1C1C1F"];
const n = VAULT_COLORS.length;
export const vaultColor = (i: number) => VAULT_COLORS[((i % n) + n) % n];
