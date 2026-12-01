import { language, setLanguage } from './i18n'

export function LanguageSwitch() {
  return (
    <div className="languages" role="group" aria-label={language === 'en' ? 'Language' : 'Язык'}>
      {(['ru', 'en'] as const).map((code) => (
        <button
          key={code}
          type="button"
          lang={code}
          onClick={() => code !== language && setLanguage(code)}
          aria-pressed={code === language}
        >
          {code.toUpperCase()}
        </button>
      ))}
    </div>
  )
}
