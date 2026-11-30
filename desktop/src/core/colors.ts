/** Цвета темы без привязки к окну: их проверяют тесты (colors.test.ts). */

export interface Accent {
  fill: string
  text: string
  onFill: string
}

export type ThemeMode = 'system' | 'dark' | 'black' | 'light'
export type ResolvedTheme = 'dark' | 'black' | 'light'

export const accentPresets = {
  indigo: { dark: '#A6ADFF', light: '#514BCA' },
  cobalt: { dark: '#7EACFF', light: '#2855B6' },
  iris: { dark: '#B59AFF', light: '#6D3FB2' },
  lagoon: { dark: '#55D6CF', light: '#006A65' },
  glacier: { dark: '#88CBF0', light: '#17648B' },
  orchid: { dark: '#E5A3ED', light: '#893E94' },
  raspberry: { dark: '#FF92AD', light: '#9D3153' },
} as const

// Основание, карточка, приподнятая панель, разделитель — одни и те же четыре роли у всех клиентов.
export const surfacePalettes = {
  original: { dark: ['#0D1016','#151A23','#222A37','#2E3848'], light: ['#F8F9FD','#EEF0F7','#E2E5F0','#D2D6E4'] },
  midnight: { dark: ['#0B1122','#151E35','#202C48','#344563'], light: ['#F3F6FF','#E8EDFA','#DAE2F5','#BBC7E1'] },
  grove: { dark: ['#0D1915','#15251E','#21362B','#354C40'], light: ['#F2F7F1','#E6EFE5','#D6E4D6','#B9CDBD'] },
  plum: { dark: ['#19121C','#251B2A','#35273B','#4D3956'], light: ['#FAF4FA','#F2E8F2','#E7D9E8','#CEBBD0'] },
} as const

export type SurfacePalette = keyof typeof surfacePalettes
export type AccentPreset = keyof typeof accentPresets

export function isAccentPreset(value: unknown): value is AccentPreset {
  return typeof value === 'string' && Object.prototype.hasOwnProperty.call(accentPresets, value)
}

export function isSurfacePalette(value: unknown): value is SurfacePalette {
  return typeof value === 'string' && Object.prototype.hasOwnProperty.call(surfacePalettes, value)
}

export type AccentMode = keyof typeof accentPresets | 'system' | 'cover' | 'custom' | 'brand'
export interface PersonalStyle {
  theme: ThemeMode
  surfacePalette: SurfacePalette
  accent: AccentMode
  accentColor: string
  corners: 'sharp' | 'normal' | 'round'
  highContrast: boolean
}

export function personalStyle({ theme, surfacePalette, accent, accentColor, corners, highContrast }: PersonalStyle): PersonalStyle {
  return { theme, surfacePalette, accent, accentColor, corners, highContrast }
}

export function isPersonalStyle(value: unknown): value is PersonalStyle {
  if (!value || typeof value !== 'object') return false
  const style = value as Partial<PersonalStyle>
  return ['system','dark','black','light'].includes(style.theme ?? '')
    && isSurfacePalette(style.surfacePalette)
    && (isAccentPreset(style.accent) || ['system','cover','custom','brand'].includes(style.accent ?? ''))
    && /^#[0-9a-f]{6}$/i.test(style.accentColor ?? '') && ['sharp','normal','round'].includes(style.corners ?? '')
    && typeof style.highContrast === 'boolean'
}

export function presetAccent(preset: AccentPreset, theme: ResolvedTheme): Accent {
  const light = theme === 'light'
  const fill = accentPresets[preset][light ? 'light' : 'dark']
  return { fill, text: fill, onFill: light ? '#ffffff' : preset === 'indigo' ? '#111830' : '#111329' }
}

export function resolveTheme(mode: ThemeMode, systemDark: boolean): ResolvedTheme {
  if (mode === 'system') return systemDark ? 'dark' : 'light'
  return mode
}

type RGB = readonly [number, number, number]

function channels(hex: string): RGB {
  const value = parseInt(hex.replace('#', ''), 16)
  return [(value >> 16) & 255, (value >> 8) & 255, value & 255]
}

function mix(a: RGB, b: RGB, fraction: number): RGB {
  const channel = (i: 0 | 1 | 2) => Math.round(a[i] + (b[i] - a[i]) * fraction)
  return [channel(0), channel(1), channel(2)]
}

function brightness([red, green, blue]: RGB): number {
  const linear = (byte: number) => {
    const value = byte / 255
    return value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4
  }
  return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
}

export function luminance(hex: string): number {
  return /^#?[0-9a-f]{6}$/i.test(hex.trim()) ? brightness(channels(hex.trim())) : 0.5
}

function contrast(a: number, b: number) {
  return (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05)
}

const surfaces = {
  dark: ['#151720', '#1d202c', '#292c3a'].map(channels),
  light: ['#f8f9fd', '#eef0f7', '#e2e5f0'].map(channels),
}
const customCache = new Map<'light' | 'dark', { raw: string; accent: Accent }>()

export function customAccent(raw: string, theme: ResolvedTheme): Accent {
  const mode = theme === 'light' ? 'light' : 'dark'
  const saved = customCache.get(mode)
  if (saved?.raw === raw) return saved.accent
  if (!/^#?[0-9a-f]{6}$/i.test(raw)) return presetAccent('indigo', theme)

  // Подбор идёт и для слегка окрашенных панелей, поэтому один оттенок читается в тексте и на кнопке.
  const base = channels(raw)
  const endpoint: RGB = mode === 'light' ? [0, 0, 0] : [255, 255, 255]
  let result = base
  let ink = brightness(base)
  for (let step = 0; step <= 50; step++) {
    result = mix(base, endpoint, step / 50)
    ink = brightness(result)
    if (surfaces[mode].every((surface) => contrast(ink, brightness(mix(surface, result, 0.14))) >= 4.55)) break
  }
  const fill = '#' + result.map((byte) => byte.toString(16).padStart(2, '0')).join('')
  const accent = { fill, text: fill, onFill: contrast(ink, 0) > contrast(ink, 1) ? '#000000' : '#ffffff' }
  customCache.set(mode, { raw, accent })
  return accent
}
