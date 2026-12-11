/**
 * The rolling amplitude trace both recorders draw while recording (Mac
 * `RecordingWaveform`, iPhone `RecordingLevelWaveform`): a fixed row of
 * rounded bars, newest on the right, silence as the dotted baseline.
 */

const BAR_COUNT = 48
const BAR_WIDTH = 2
const BAR_GAP = 2
export const WAVEFORM_CSS_WIDTH = BAR_COUNT * (BAR_WIDTH + BAR_GAP) - BAR_GAP
export const WAVEFORM_CSS_HEIGHT = 28

/** A silent trace, one amplitude (0…1) per bar. */
export function silentBars(): number[] {
  return Array.from({ length: BAR_COUNT }, () => 0)
}

/** Append the newest amplitude and drop the oldest past the bar count. */
export function pushBar(bars: number[], amplitude: number): void {
  bars.push(Math.min(1, amplitude))
  bars.splice(0, bars.length - BAR_COUNT)
}

export interface WaveformCanvas {
  context: CanvasRenderingContext2D
  /** The bars' fill: the canvas's own text color, so they follow the theme. */
  color: string
}

/** Size the canvas for the screen's pixel ratio; `null` without a 2D context. */
export function prepareWaveformCanvas(canvas: HTMLCanvasElement | null): WaveformCanvas | null {
  const context = canvas?.getContext('2d')
  if (!canvas || !context) {
    return null
  }
  const scale = window.devicePixelRatio || 1
  canvas.width = WAVEFORM_CSS_WIDTH * scale
  canvas.height = WAVEFORM_CSS_HEIGHT * scale
  context.scale(scale, scale)
  return { context, color: getComputedStyle(canvas).color }
}

export function drawWaveformBars(
  { context, color }: WaveformCanvas,
  bars: readonly number[],
): void {
  context.clearRect(0, 0, WAVEFORM_CSS_WIDTH, WAVEFORM_CSS_HEIGHT)
  context.fillStyle = color
  for (const [index, amplitude] of bars.entries()) {
    const height = Math.max(BAR_WIDTH, amplitude * WAVEFORM_CSS_HEIGHT)
    const left = index * (BAR_WIDTH + BAR_GAP)
    const top = (WAVEFORM_CSS_HEIGHT - height) / 2
    // roundRect is Safari 16+; an un-updated older WebKit still records,
    // it just gets square bars instead of a crash.
    if (typeof context.roundRect === 'function') {
      context.beginPath()
      context.roundRect(left, top, BAR_WIDTH, height, BAR_WIDTH / 2)
      context.fill()
    } else {
      context.fillRect(left, top, BAR_WIDTH, height)
    }
  }
}
