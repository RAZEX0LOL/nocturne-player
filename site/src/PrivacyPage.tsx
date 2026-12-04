import { GuideLayout, words, type GuideSection } from './GuideLayout'
import { localizePath, t } from './i18n'

export function Privacy() {
  const sections: GuideSection[] = [
    {
      id: 'collection', title: t('Какие данные мы собираем'),
      body: <p>
        {t('Никаких. У Nocturne Player нет собственного сервера, который мог бы что-то получать: разработчик не видит ни твою медиатеку, ни то, что ты слушаешь, ни адрес твоего сервера.')}
      </p>,
    },
    {
      id: 'connections', title: t('Куда приложение обращается'),
      body: <ul>
        <li>
          <strong>{t('Твой сервер Navidrome')}</strong>{' '}
          {t('— адрес, логин и пароль вводишь ты. Туда уходят запросы за музыкой, обложками и плейлистами, а также отметки о прослушивании, оценки и очередь. Этим сервером распоряжаешься ты.')}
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
      id: 'children', title: t('Дети'),
      body: <p>{t('Приложение не предназначено специально для детей и не собирает данные ни у кого, включая детей.')}</p>,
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
    meta={<time dateTime="2026-12-04">{words('Обновлено 4 декабря 2026 года.', 'Updated 4 December 2026.')}</time>} sections={sections} />
}
