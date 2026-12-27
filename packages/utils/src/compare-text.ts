/** The order of two texts by their characters: the same on every machine, whatever its language. */
export function compareText(left: string, right: string): number {
  return left < right ? -1 : Number(left > right)
}
