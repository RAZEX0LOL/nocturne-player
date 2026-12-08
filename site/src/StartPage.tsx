import { useEffect, useRef, useState } from 'react'
import { GuideLayout, words, type GuideSection } from './GuideLayout'
import { localizePath, t } from './i18n'

function Code({ name, children }: { name: string; children: string }) {
  const [status, setStatus] = useState<'idle' | 'copied' | 'selected'>('idle')
  const code = useRef<HTMLElement>(null)
  const timer = useRef<number | undefined>(undefined)
  useEffect(() => () => window.clearTimeout(timer.current), [])

  async function copy() {
    window.clearTimeout(timer.current)
    try {
      await navigator.clipboard.writeText(children)
      setStatus('copied')
    } catch {
      const selection = window.getSelection()
      if (code.current && selection) {
        const range = document.createRange()
        range.selectNodeContents(code.current)
        selection.removeAllRanges()
        selection.addRange(range)
        setStatus('selected')
      }
    }
    timer.current = window.setTimeout(() => setStatus('idle'), 2600)
  }

  return <div className="guide-code">
    <div className="guide-code-head">
      <span>{name}</span>
      <button type="button" onClick={copy} aria-live="polite">
        {status === 'copied' ? t('Скопировано') : status === 'selected'
          ? words('Скопируй выделенное', 'Copy selected text') : t('Скопировать')}
      </button>
    </div>
    <pre tabIndex={0} aria-label={name}><code ref={code}>{children}</code></pre>
  </div>
}

const compose = `services:
  navidrome:
    image: navidrome/navidrome:latest
    user: "1000:1000"
    restart: unless-stopped
    ports:
      - "4533:4533"
    environment:
      ND_LOGLEVEL: info
      ND_SCANNER_SCHEDULE: "@every 1m"
    volumes:
      - ./data:/data
      - ./music:/music:ro`

export function Start() {
  const sections: GuideSection[] = [
    {
      id: 'local', title: words('Музыка с устройства', 'Music on your device'),
      body: <>
        <p>{words('При первом запуске выбери «Начать без сервера». Добавляй музыку с устройства или по прямой ссылке. Плеер запомнит выбор. Если позже появится свой сервер, его можно подключить в настройках.', 'On first launch, choose “Start without a server”. Add music from this device or a direct audio link. The player remembers your choice. If you get a server later, connect it in Settings.')}</p>
        <p>{t('На Android открой «Медиатека → На телефоне» и нажми «Файлы» или «Папка». Выбранная музыка копируется в приложение и играет без интернета. Если сервер уже подключён, отключать его не нужно.')}</p>
        <p>{t('На iPhone и iPad открой раздел музыки на устройстве и добавь файлы или папку. Можно также отправить аудиофайл через «Поделиться → Nocturne Player». На компьютере добавь файлы или папку в локальную медиатеку.')}</p>
      </>,
    }, {
      id: 'prepare', title: words('Подготовь сервер', 'Prepare your server'),
      body: <>
        <p>{words('Выбери компьютер, NAS или VPS, который будет включён, пока играет музыка. Установи на него', 'Choose a computer, NAS or VPS that can stay on while you listen. Install')}{' '}
          <a href="https://docs.docker.com/get-started/get-docker/">Docker</a>{words(' и создай папку ', ' and create a directory such as ')}<code>~/navidrome</code>.</p>
        <p>{words('Сохрани в ней этот файл. Navidrome получит доступ к музыке только для чтения и будет проверять новые треки раз в минуту.', 'Save this file inside the directory. Navidrome will have read-only access to the music folder and scan it for new tracks every minute.')}</p>
        <Code name="docker-compose.yml">{compose}</Code>
        <p>{words('Рядом создай папки ', 'In the same directory, create ')}<code>music</code>{words(' для музыкальных файлов и ', ' for the music files and ')}<code>data</code>{words(' для базы Navidrome, оценок и истории прослушиваний.', ' for Navidrome’s database, ratings and listening history.')}</p>
        <p>{words('В Linux и macOS проверь значения ', 'On Linux and macOS, check ')}<code>id -u</code>{words(' и ', ' and ')}<code>id -g</code>{words('. Если они отличаются от 1000, подставь свою пару в ', '. If they differ from 1000, enter your pair in ')}<code>user</code>{words('. Этот пользователь должен иметь право записи в data и чтения из music.', '. This user needs write access to data and read access to music.')}</p>
      </>,
    }, {
      id: 'music', title: t('Положи музыку'),
      body: <>
        <p>{words('Скопируй записи в ', 'Copy your audio files into ')}<code>music</code>{words('. Можно разложить их по исполнителям и альбомам.', '. You can group them by artist and album.')}</p>
        <Code name={words('Пример папки', 'Folder example')}>{t('ПРИМЕР_ПАПОК')}</Code>
        <p>{words('Navidrome читает исполнителя и альбом из тегов файла. Если записи попали не в тот альбом, проверь теги в', 'Navidrome reads artist and album names from file tags. If tracks land in the wrong album, check the tags in')}{' '}
          <a href="https://picard.musicbrainz.org/">MusicBrainz Picard</a>{words('. Подойдут MP3, FLAC, M4A, Ogg, Opus и WAV.', '. Supported formats include MP3, FLAC, M4A, Ogg, Opus and WAV.')}</p>
      </>,
    }, {
      id: 'launch', title: t('Запусти сервер'),
      body: <>
        <p>{words('В терминале открой папку с файлом ', 'In a terminal, open the directory containing ')}<code>docker-compose.yml</code>{words(' и выполни команду.', ' and run the command below.')}</p>
        <Code name={words('Терминал', 'Terminal')}>docker compose up -d</Code>
        <p>{words('Открой ', 'Open ')}<code>http://localhost:4533</code>{words(' в браузере на сервере и создай учётную запись администратора. Эти данные понадобятся для входа в плеер. Первое сканирование большой коллекции может занять несколько минут.', ' in a browser on the server and create an administrator account. Use these credentials to sign in to the player. The first scan of a large library can take a few minutes.')}</p>
      </>,
    }, {
      id: 'connect', title: t('Подключи Nocturne Player'), linkTitle: words('Подключение плеера', 'Connect the player'),
      body: <>
        <p><a href={localizePath('/#download')}>{t('Скачай приложение')}</a>{words(', открой экран подключения и введи адрес Navidrome, логин и пароль. Данные входа защищаются системным хранилищем устройства.', ', open the connection screen and enter your Navidrome address, username and password. Sign-in details are protected by the device’s secure storage.')}</p>
        <ul><li>{words('На компьютере с Navidrome используй ', 'On the computer running Navidrome, use ')}<code>http://localhost:4533</code>.</li>
          <li>{words('На телефоне или другом устройстве в той же сети введи локальный адрес сервера, например ', 'On a phone or another device on the same network, enter the server’s local address, for example ')}<code>http://192.168.1.50:4533</code>.</li></ul>
      </>,
    }, {
      id: 'away', title: t('Слушай вне дома'),
      body: <ul>
        <li><strong>{words('Офлайн.', 'Offline.')}</strong>{' '}{words('Скачай нужные альбомы и плейлисты в Nocturne Player, пока есть связь с сервером.', 'Download albums and playlists in Nocturne Player while your server is reachable.')}</li>
        <li><strong>{words('Частная сеть.', 'Private network.')}</strong>{' '}{words('Подключи сервер и устройство к', 'Connect your server and device to')}{' '}<a href="https://tailscale.com/">Tailscale</a>{' '}{t('или')}{' '}<a href="https://www.zerotier.com/">ZeroTier</a>{words(' и введи IP сервера в этой сети. С Tailscale также можно использовать полное имя MagicDNS, например ', ' and enter the server’s IP on that network. With Tailscale you can also use its full MagicDNS name, for example ')}<code>http://nas.example.ts.net:4533</code>{words('. Скопируй полное имя сервера из Tailscale и укажи свой порт и путь Navidrome.', '. Copy the server’s full name from Tailscale and use your Navidrome port and path.')}</li>
        <li><strong>{t('Свой домен.')}</strong>{' '}{words('Настрой обратный прокси (nginx или Caddy) с сертификатом HTTPS. Тогда для входа извне подойдёт адрес твоего домена.', 'Set up a reverse proxy (nginx or Caddy) with an HTTPS certificate. You can then connect from outside your home using your domain name.')}</li>
      </ul>,
    }, {
      id: 'troubleshooting', title: words('Если медиатека пуста', 'If the library is empty'),
      body: <>
        <p>{words('Проверь, что ', 'Make sure ')}<code>music</code>{words(' лежит рядом с ', ' sits next to ')}<code>docker-compose.yml</code>{words(' и содержит аудиофайлы. Посмотри, что Navidrome пишет при сканировании.', ' and contains audio files. Check the log to see what happened during the scan.')}</p>
        <Code name={words('Терминал', 'Terminal')}>docker compose logs navidrome</Code>
        <p><a href="https://www.navidrome.org/docs/installation/docker/">{words('Установка через Docker в документации Navidrome', 'Installing with Docker in the Navidrome documentation')}</a>{' · '}<a href={localizePath('/support')}>{t('Помощь с Nocturne Player')}</a></p>
      </>,
    },
  ]
  return <GuideLayout page="start" title={words('Подключи свою музыку', 'Connect your music')}
    lead={words('Добавь музыку с устройства или подключи плеер к Navidrome. Для своей сетевой медиатеки понадобятся Docker, коллекция аудиофайлов и компьютер, который останется включённым.', 'Add music from your device or connect the player to Navidrome. To host your own library, you’ll need Docker, a collection of audio files and a computer that can stay on.')}
    action={<a href={localizePath('/#download')}>{t('Скачать Nocturne Player')}</a>} sections={sections} />
}
