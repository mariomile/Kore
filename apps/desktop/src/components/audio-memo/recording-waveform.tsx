import { useEffect, useRef, type ReactElement } from 'react'
import {
  WAVEFORM_CSS_HEIGHT,
  WAVEFORM_CSS_WIDTH,
  drawWaveformBars,
  prepareWaveformCanvas,
  pushBar,
  silentBars,
} from './waveform-bars'

interface RecordingWaveformProps {
  /** The live microphone stream (from the audio-memo provider). */
  stream: MediaStream
}

const SAMPLE_INTERVAL_MS = 60

/**
 * The rolling input-level trace shown while recording: a new amplitude bar
 * every tick, scrolling left as the recording grows (silence renders as the
 * dotted baseline). Purely presentational — it taps the stream through its
 * own AudioContext and owns that lifecycle.
 */
export function RecordingWaveform({ stream }: RecordingWaveformProps): ReactElement {
  const canvasRef = useRef<HTMLCanvasElement | null>(null)

  useEffect(() => {
    const canvas = prepareWaveformCanvas(canvasRef.current)
    if (canvas === null) {
      return
    }

    let audioContext: AudioContext
    let source: MediaStreamAudioSourceNode
    try {
      audioContext = new AudioContext()
      source = audioContext.createMediaStreamSource(stream)
    } catch {
      // Context limit reached or the stream already died — keep the static
      // baseline rather than crash the tree over a decoration.
      return
    }
    const analyser = audioContext.createAnalyser()
    analyser.fftSize = 512
    source.connect(analyser)
    const samples = new Uint8Array(analyser.fftSize)
    const bars = silentBars()

    let lastSampleAt = 0
    let frame = requestAnimationFrame(function loop(now: number) {
      if (now - lastSampleAt >= SAMPLE_INTERVAL_MS) {
        lastSampleAt = now
        analyser.getByteTimeDomainData(samples)
        let peak = 0
        for (const sample of samples) {
          peak = Math.max(peak, Math.abs(sample - 128) / 128)
        }
        pushBar(bars, peak * 1.4)
        drawWaveformBars(canvas, bars)
      }
      frame = requestAnimationFrame(loop)
    })

    return () => {
      cancelAnimationFrame(frame)
      source.disconnect()
      void audioContext.close()
    }
  }, [stream])

  return (
    <canvas
      ref={canvasRef}
      aria-hidden
      className="text-destructive"
      style={{ width: WAVEFORM_CSS_WIDTH, height: WAVEFORM_CSS_HEIGHT }}
    />
  )
}
