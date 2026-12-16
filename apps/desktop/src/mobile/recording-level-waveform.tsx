import { useEffect, useRef, type ReactElement } from 'react'
import {
  WAVEFORM_CSS_HEIGHT,
  WAVEFORM_CSS_WIDTH,
  drawWaveformBars,
  prepareWaveformCanvas,
  pushBar,
  silentBars,
} from '@/components/audio-memo/waveform-bars'

interface RecordingLevelWaveformProps {
  /** Latest input level 0…1 (the plugin's ~10 Hz `recordingLevel` stream). */
  level: number
}

/** Average-power levels read quieter than desktop's peak sampling — boost. */
const LEVEL_GAIN = 2.5

/**
 * The mobile counterpart of `RecordingWaveform`: the same rolling
 * amplitude trace, fed by the native recorder's metering events instead of
 * an AnalyserNode on a MediaStream (the native recorder has no stream to
 * tap). A new bar lands per level event, scrolling left as the recording
 * grows; silence renders as the dotted baseline.
 */
export function RecordingLevelWaveform({ level }: RecordingLevelWaveformProps): ReactElement {
  const canvasRef = useRef<HTMLCanvasElement | null>(null)
  const barsRef = useRef<number[]>(silentBars())

  useEffect(() => {
    const canvas = prepareWaveformCanvas(canvasRef.current)
    if (canvas === null) {
      return
    }
    pushBar(barsRef.current, level * LEVEL_GAIN)
    drawWaveformBars(canvas, barsRef.current)
  }, [level])

  return (
    <canvas
      ref={canvasRef}
      aria-hidden
      className="text-destructive"
      style={{ width: WAVEFORM_CSS_WIDTH, height: WAVEFORM_CSS_HEIGHT }}
    />
  )
}
