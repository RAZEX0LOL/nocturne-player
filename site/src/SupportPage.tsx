import { GuideLayout, words, type GuideSection } from './GuideLayout'
import { localizePath, t } from './i18n'

const email = 'rasulhattaev715@gmail.com'

export function Support() {
  const sections: GuideSection[] = [
    {
      id: 'install', title: t('Установить приложение'),
      body: <>
        <p>{words('На iPhone и iPad установи Nocturne Player из App Store. Для Mac есть версия в магазине и установщик для Apple Silicon. Версии для Windows, Linux и Android можно скачать с сайта.', 'Install Nocturne Player from the App Store on iPhone or iPad. On Mac, use the App Store or download the Apple Silicon installer. Windows, Linux and Android installers are available on the website.')}</p>
        <p><a href="https://apps.apple.com/app/id6814215090">{t('Открыть в App Store')}</a>{' · '}<a href={localizePath('/#download')}>{t('Все платформы')}</a></p>
      </>,
    }, {
      id: 'start', title: t('Первый запуск'),
      body: <>
        <p>{words('При первом запуске нажми «Начать без сервера». В «Обзоре» выбери «Добавить музыку», чтобы добавить файлы или прямую ссылку на аудио. Когда вернёшься, здесь можно продолжить трек с того же места. Все песни и альбомы собраны в «Медиатеке».', 'On first launch, choose “Start without a server”. In Overview, choose “Add music” to add files or a direct audio link. When you return, you can resume your track where you left off. Find all your tracks and albums in Library.')}</p>
        <p>{words('Если у тебя уже есть Navidrome или Subsonic, нажми «Подключить сервер» и введи адрес, имя пользователя и пароль. Подключить сервер позже можно в настройках.', 'If you already use Navidrome or Subsonic, choose “Connect a server” and enter its address, your username and password. You can also connect later in Settings.')}{' '}<a href={localizePath('/start#prepare')}>{words('Настроить Navidrome', 'Set up Navidrome')}</a>.</p>
      </>,
    }, {
      id: 'local', title: words('Музыка с устройства', 'Music on your device'),
      body: <>
        <p>{t('На Android открой «Медиатека → На телефоне» и нажми «Файлы» или «Папка». Выбранная музыка копируется в приложение и играет без интернета. Если сервер уже подключён, отключать его не нужно.')}</p>
        <p>{t('На iPhone и iPad открой раздел музыки на устройстве и добавь файлы или папку. Можно также отправить аудиофайл через «Поделиться → Nocturne Player». На компьютере добавь файлы или папку в локальную медиатеку.')}</p>
      </>,
    }, {
      id: 'connection', title: t('Не подключается к серверу'), linkTitle: words('Соединение с сервером', 'Server connection'),
      body: <ul>
        <li>{words('Проверь полный адрес вместе с ', 'Check the full address, including ')}<code>http://</code>{' '}{t('или')}{' '}<code>https://</code>{words(' и портом. Пример для домашней сети — ', ' and the port. A home network address might be ')}<code>http://192.168.1.50:4533</code>.</li>
        <li>{t('Телефон и сервер должны быть в одной сети, если адрес внутренний.')}</li>
        <li>{t('Логин и пароль — те же, что на странице Navidrome в браузере.')}</li>
        <li>{words('Для подключения по HTTP через Tailscale включи его на устройстве и сервере. Введи полный адрес с именем MagicDNS, например ', 'To connect over HTTP through Tailscale, enable it on your device and server. Enter the full URL with the server’s MagicDNS name, for example ')}<code>http://nas.example.ts.net:4533</code>{words('. Проверь этот же адрес в браузере на устройстве. Для публичного домена используй HTTPS.', '. Try the same address in the browser on your device. Use HTTPS for a public domain.')}</li>
      </ul>,
    }, {
      id: 'recent-tracks', title: words('Где недавно добавленная песня?', 'Where is a recently added song?'), linkTitle: words('Новые треки', 'New tracks'),
      body: <ol>
        <li>{words('Открой Navidrome в браузере и найди песню по названию. Если она ещё не появилась, дождись сканирования музыкальной папки на сервере.', 'Open Navidrome in a browser and search for the song title. If it has not appeared yet, wait for the server to scan the music folder.')}</li>
        <li>{words('В плеере обнови главную. В разделе новых треков учитывается дата добавления песни, которую сообщил сервер. Песня может находиться в давно выпущенном альбоме.', 'Refresh Home in the player. The new tracks section uses the date the server reports for each song. A recent addition can belong to an older album.')}</li>
        <li>{words('Если твой сервер не передаёт дату песни или в твоей версии плеера ещё нет общей ленты, открой альбом и обнови его список треков.', 'If your server omits song dates or your player version does not yet have the library-wide feed, open the album and refresh its track list.')}</li>
      </ol>,
    }, {
      id: 'offline', title: words('Как проверить музыку перед поездкой?', 'How do I check my music before a trip?'), linkTitle: words('Музыка без сети', 'Offline music'),
      body: <ol>
        <li>{words('Открой плейлист и включи «Хранить на устройстве». Счётчик «Готово» показывает, сколько позиций уже доступно без сети.', 'Open a playlist and choose “Keep on this device”. The ready count shows how many playlist entries you can already play offline.')}</li>
        <li>{words('Если загрузки ждут Wi-Fi, подключись к Wi-Fi или измени ограничение в настройках загрузок. Если закончилось место, освободи его и повтори загрузку.', 'If downloads are waiting for Wi-Fi, connect to Wi-Fi or change your download preferences. If storage is full, free some space and retry.')}</li>
        <li>{words('Для проверки включи авиарежим и открой плейлист. Скачанные песни и импортированные файлы доступны и после перезапуска приложения.', 'To check, turn on airplane mode and open the playlist. Downloaded songs and imported files remain available after restarting the app.')}</li>
      </ol>,
    }, {
      id: 'playback', title: words('Если трек играет без звука', 'If the track plays silently'), linkTitle: words('Звук и воспроизведение', 'Sound and playback'),
      body: <>
        <ol>
          <li>{words('На экране плеера открой выбор аудиовыхода. Проверь, куда направляется музыка, и прибавь громкость устройства.', 'Open the audio output control in the player. Check where the music is going and turn up the device volume.')}</li>
          <li>{words('На iPhone, iPad, Android и Mac из App Store открой меню плеера и выбери «Восстановить звук». На компьютере с версией с сайта эта команда находится в разделе «Вывод». Если её там ещё нет, открой «Информация о треке» в меню играющей песни. Восстановление сохраняет очередь и позицию.', 'On iPhone, iPad, Android and the Mac App Store edition, open the player menu and choose “Restore audio”. In the desktop edition from the website, open the output controls. In earlier versions, look in “Track information” in the current song’s menu. Restoring audio keeps your queue and playback position.')}</li>
          <li>{words('Если звук пропадает только в фоне на Android, проверь ограничения батареи для Nocturne Player. Если проблема только с потоковой музыкой, попробуй изменить качество потока в настройках.', 'If playback stops only in the background on Android, check the battery restrictions for Nocturne Player. If only streamed tracks are affected, try a different streaming quality in settings.')}</li>
        </ol>
      </>,
    }, {
      id: 'lyrics', title: words('Как открыть текст песни', 'Finding song lyrics'), linkTitle: words('Тексты песен', 'Lyrics'),
      body: <p>{words('Открой играющий трек и нажми кнопку текста песни в нижней панели. Плеер сначала запрашивает текст у твоего сервера. Для дополнительного поиска включи LRCLIB в настройках. В базу передаются название, исполнитель и длительность трека.', 'Open the current track and select lyrics from the bottom controls. The player asks your server first. For an additional lyrics search, enable LRCLIB in settings. The lookup sends the track title, artist and duration.')}</p>,
    }, {
      id: 'appearance', title: words('Как изменить оформление', 'Changing the appearance'), linkTitle: words('Оформление', 'Appearance'),
      body: <p>{words('Открой «Оформление» в настройках. Палитра задаёт цвет поверхностей, акцент выделяет кнопки и активные элементы. Включи повышенный контраст для более чётких границ или сохрани сочетание в «Мой стиль».', 'Open Appearance in settings. The palette sets background colours, while the accent highlights buttons and active controls. Turn on high contrast for stronger outlines or save the combination in My style.')}</p>,
    }, {
      id: 'contact', title: words('Написать разработчику', 'Contact the developer'),
      body: <>
        <p>{words('Опиши, что произошло, и укажи модель устройства, версию системы и номер версии Nocturne Player из настроек. При проблемах со звуком также укажи аудиовыход и продолжал ли двигаться таймер трека.', 'Describe what happened and include your device model, operating system version and the Nocturne Player version shown in settings. For audio issues, include the selected output and whether the track timer kept moving.')}</p>
        <p><a href={'mailto:' + email + '?subject=Nocturne%20Player'}>{email}</a></p>
      </>,
    },
  ]
  return <GuideLayout page="support" title={t('Помощь с Nocturne Player')}
    lead={words('Как подключить медиатеку, добавить музыку с телефона и восстановить звук во время прослушивания.', 'How to connect your library, add music from your phone and restore audio during playback.')}
    action={<a href="#contact">{words('Написать разработчику', 'Contact the developer')}</a>} sections={sections} />
}
