import { GuideLayout, words, type GuideSection } from './GuideLayout'
import { localizePath, t } from './i18n'

export function Privacy() {
  const sections: GuideSection[] = [
    {
      id: 'collection', title: t('Какие данные мы собираем'),
      body: <p>
        {t('Приложение не отправляет разработчику твою медиатеку, историю прослушиваний или адрес твоего сервера.')}
      </p>,
    },
    {
      id: 'connections', title: t('Куда приложение обращается'),
      body: <ul>
        <li>
          <strong>{t('Твой сервер Navidrome')}</strong>{' '}
          {t('— ты сам выбираешь сервер и вводишь данные для входа. На этот сервер уходят запросы за музыкой, обложками и плейлистами, а также отметки о прослушивании, оценки и очередь. К этим данным имеет доступ администратор сервера.')}
          {' '}{words('При сохранении очереди сервер получает случайный идентификатор установки. По нему плеер отличает свою очередь от сохранённой на другом устройстве.', 'When you save a queue, the server receives a random installation identifier. The player uses it to distinguish its own queue from one saved on another device.')}
        </li>
        <li>
          <strong>LRCLIB</strong>{' '}
          {t('— открытая база текстов песен. Приложение обращается к ней, только если ты включил поиск текстов в настройках. Отправляются название трека, исполнитель и длительность — без сведений о тебе и твоём сервере.')}
        </li>
        <li>
          <strong>GitHub</strong>{' '}
          {t('— оттуда скачиваются обновления на компьютере и Android. Это обычная загрузка файла, без учётных записей. В App Store обновления приходят через Apple.')}
        </li>
        <li>
          <strong>Discord</strong>{' '}
          {t('— только на компьютере и если ты включил статус. Информация о треке передаётся локально приложению Discord; Discord может показать её другим пользователям в твоём статусе.')}
        </li>
        <li>
          {t('Встроенное окно браузера (добавление музыки из интернета) открывает те сайты, которые ты сам в нём открываешь, и ведёт себя как обычный браузер.')}
        </li>
        <li>
          {words('Когда ты слушаешь или скачиваешь аудио по ссылке, плеер запрашивает файл у сайта, на который ведёт ссылка. Адрес трека и история его загрузки сохраняются на устройстве.', 'When you stream or download audio from a link, the player requests the file from the linked site. The track address and its download history are stored on your device.')}
        </li>
      </ul>,
    },
    {
      id: 'device', title: t('Что хранится на устройстве'),
      body: <p>
        {t('Данные входа защищены системным хранилищем устройства. Импортированная и скачанная музыка, обложки и настройки хранятся локально. Чтобы удалить данные входа, отключи сервер в приложении: удаление приложения не всегда очищает системное хранилище паролей. Исходные файлы и музыка на твоём сервере остаются у тебя.')}
      </p>,
    },
    {
      id: 'listening-history', title: words('История прослушиваний и итоги года', 'Listening history and Year in Music'),
      body: <>
        <p>{words('В течение года плеер сохраняет на устройстве, какие треки ты слушал, когда и как долго. В декабре по этим записям он составляет твои итоги. История и итоги не отправляются разработчику.', 'Throughout the year, the player keeps a record on your device of which tracks you played, when and for how long. In December it uses those records to create your recap. Your history and recap are never sent to the developer.')}</p>
        <p>{words('Когда ты открываешь итоги, плеер при необходимости сверяет время с nocturne.razex.online. Сайт и обслуживающий его Cloudflare видят IP-адрес соединения. На нашем сервере запросы к /recap-time не записываются в журнал доступа. Плеер не передаёт названия треков, данные аккаунта или постоянный идентификатор устройства. При обычном прослушивании такая проверка не выполняется.', 'When you open your recap, the player checks the time with nocturne.razex.online if needed. The site and its provider Cloudflare see the IP address of the connection. Access logging is disabled for this endpoint on our server. The player sends no track titles, account details or persistent device identifier. Regular playback never triggers this check.')}</p>
        <p>{words('Если ты подключил Navidrome, этот сервер получает отметки о прослушивании серверных треков. В итогах можно по своему желанию добавить историю из аккаунта на этом сервере. Карточка для отправки создаётся на устройстве. Ты сам выбираешь, с кем ею поделиться.', 'If you connect to Navidrome, that server receives playback reports for its tracks. You can choose to include listening history from your account on that server in your recap. The player creates the share card on your device, and you choose whom to share it with.')}</p>
      </>,
    },
    {
      id: 'children', title: t('Дети'),
      body: <p>{t('Приложение рассчитано на широкую аудиторию. Оно не запрашивает возраст. Описанные здесь правила одинаковы для всех пользователей.')}</p>,
    },
    {
      id: 'changes', title: t('Изменения'),
      body: <p>
        {t('Если что-то в этой политике изменится, новая версия появится на этой странице с новой датой. Приложение не начнёт собирать данные молча.')}
      </p>,
    },
    {
      id: 'contact', title: t('Связаться'),
      body: <p>
        {t('Вопросы о приложении и о приватности — на странице поддержки:')}{' '}
        <a href={localizePath('/support')}>
          nocturne.razex.online/support
        </a>
        .
      </p>,
    },
  ]
  return <GuideLayout page="privacy" title={t('Политика конфиденциальности')}
    lead={words('Nocturne Player хранит личную медиатеку на устройстве. За музыкой плеер обращается к твоему серверу или к выбранному тобой источнику. В приложении нет рекламы и аналитики.', 'Nocturne Player stores your personal library on your device. To play online music, it contacts your server or a source you choose. The app has no ads or analytics.')}
    meta={<time dateTime="2026-12-15">{words('Обновлено 15 декабря 2026 года.', 'Updated 15 December 2026.')}</time>} sections={sections} />
}
