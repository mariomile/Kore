/** A number of notes as a label: "1 note" / "1,204 notes". */
export function noteCountLabel(count: number): string {
  return `${count.toLocaleString()} ${count === 1 ? 'note' : 'notes'}`
}
