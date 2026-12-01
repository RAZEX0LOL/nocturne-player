import { useRef, useState } from 'react'
import { language } from './i18n'

const label = (ru: string, en: string) => (language === 'ru' ? ru : en)
const clock = (seconds: number) => `0:${String(Math.floor(seconds)).padStart(2, '0')}`

export function RecordPreview() {
  const audio = useRef<HTMLAudioElement>(null)
  const [playing, setPlaying] = useState(false)
  const [elapsed, setElapsed] = useState(0)
  const [duration, setDuration] = useState(24)
  const [failed, setFailed] = useState(false)

  async function toggle() {
    const player = audio.current
    if (!player) return
    if (player.error) {
      player.load()
    } else if (!player.paused) {
      player.pause()
      return
    }
    setFailed(false)
    try {
      await player.play()
    } catch {
      setFailed(true)
    }
  }

  return (
    <div className="record-preview">
      <div className="sleeve-stage" aria-hidden="true">
        <div className={'vinyl' + (playing ? ' spinning' : '')}>
          <div className="vinyl-label" />
        </div>
        <div className="record-sleeve">
          <img src="/listening/parallels.webp" width="800" height="800" alt="" fetchPriority="high" />
          <div className="sleeve-type">
            <span>{label('Свет внутри', 'Inner Light')}</span>
            <strong>{label('Параллели', 'Parallels')}</strong>
          </div>
        </div>
      </div>
      <div className="audition">
        <button
          className="audition-play"
          type="button"
          aria-label={
            playing
              ? label('Приостановить демотрек', 'Pause demo track')
              : label('Послушать демотрек', 'Play demo track')
          }
          onClick={toggle}
        >
          <svg width="20" height="20" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true">
            {playing ? <path d="M5 4h5v16H5zm9 0h5v16h-5z" /> : <path d="M7 3.8 21 12 7 20.2z" />}
          </svg>
        </button>
        <div className="audition-title">
          <small>{label('Демотрек', 'Demo track')}</small>
          <strong>{label('Первый свет', 'First Light')}</strong>
        </div>
        <div className="audition-progress">
          <progress value={elapsed} max={duration} aria-label={label('Позиция в демотреке', 'Demo track progress')} />
          <span>
            {clock(elapsed)} / {clock(duration)}
          </span>
        </div>
      </div>
      <audio
        ref={audio}
        preload="none"
        src="/listening/first-light.mp3"
        onPlay={() => setPlaying(true)}
        onPause={() => setPlaying(false)}
        onTimeUpdate={() => setElapsed(audio.current?.currentTime ?? 0)}
        onLoadedMetadata={() => {
          const length = audio.current?.duration
          if (length && Number.isFinite(length)) setDuration(length)
        }}
        onEnded={() => {
          setPlaying(false)
          setElapsed(0)
        }}
        onError={() => {
          setPlaying(false)
          setFailed(true)
        }}
      />
      {failed && (
        <p className="audio-error" role="status">
          {label('Демотрек не загрузился. Попробуй ещё раз.', 'The demo track could not load. Try again.')}
        </p>
      )}
    </div>
  )
}
