import { describe, expect, test } from 'bun:test'
import { accentPresets, customAccent, luminance, presetAccent, resolveTheme, isPersonalStyle, personalStyle, surfacePalettes } from './colors'

describe('тема и свой акцент', () => {
  test('«как в системе» следует за системой, остальные — как выбраны', () => {
    expect(resolveTheme('system', true)).toBe('dark')
    expect(resolveTheme('system', false)).toBe('light')
    expect(resolveTheme('black', false)).toBe('black')
    expect(resolveTheme('light', true)).toBe('light')
  })

  test('стандартный тёмный индиго совпадает с макетом', () => {
    expect(presetAccent('indigo', 'dark')).toEqual({ fill: '#A6ADFF', text: '#A6ADFF', onFill: '#111830' })
  })

  test('готовые акценты дают контраст на кнопке и поверхности в обеих темах', () => {
    const contrast = (a: string, b: string) => {
      const [lo, hi] = [luminance(a), luminance(b)].sort((x, y) => x - y)
      return (hi! + 0.05) / (lo! + 0.05)
    }
    for (const name of Object.keys(accentPresets) as Array<keyof typeof accentPresets>) {
      for (const theme of ['light', 'dark', 'black'] as const) {
        const accent = presetAccent(name, theme)
        expect(contrast(accent.onFill, accent.fill)).toBeGreaterThanOrEqual(4.5)
        expect(contrast(accent.text, theme === 'light' ? '#e2e5f0' : '#292c3a')).toBeGreaterThanOrEqual(4.5)
      }
    }
  })

  test('яркость по WCAG: белый 1, чёрный 0, кривой цвет — середина', () => {
    expect(luminance('#ffffff')).toBeCloseTo(1)
    expect(luminance('#000000')).toBeCloseTo(0)
    expect(luminance('not a color')).toBe(0.5)
  })

  test('свой RGB преобразуется одинаково на всех платформах', () => {
    for (const [raw, dark, light] of [
      ['#000000', '#adadad', '#000000'],
      ['#ffffff', '#ffffff', '#575757'],
      ['#4ade80', '#4ade80', '#216238'],
      ['#9698ff', '#9ea0ff', '#51528a'],
    ] as const) {
      expect(customAccent(raw, 'dark')).toEqual({ fill: dark, text: dark, onFill: '#000000' })
      expect(customAccent(raw, 'light')).toEqual({ fill: light, text: light, onFill: '#ffffff' })
      expect(customAccent(raw, 'black')).toEqual(customAccent(raw, 'dark'))
    }
  })
})

describe('палитры и личный стиль', () => {
  test('акцент на кнопках и всех рабочих поверхностях имеет контраст не ниже 4,5', () => {
    const ratio = (a: string, b: string) => {
      const first = luminance(a), second = luminance(b)
      return (Math.max(first, second) + 0.05) / (Math.min(first, second) + 0.05)
    }
    for (const palette of Object.values(surfacePalettes)) {
      for (const theme of ['dark','light'] as const) {
        for (const name of Object.keys(accentPresets) as (keyof typeof accentPresets)[]) {
          const accent = presetAccent(name, theme)
          expect(ratio(accent.fill, accent.onFill)).toBeGreaterThanOrEqual(4.5)
          for (const surface of palette[theme].slice(0,3)) expect(ratio(accent.text, surface)).toBeGreaterThanOrEqual(4.5)
        }
      }
    }
  })

  test('личный стиль хранит только оформление и опознаёт устаревшие/повреждённые записи', () => {
    const profile = {theme:'black', surfacePalette:'grove', accent:'custom', accentColor:'#578c98', corners:'round', highContrast:true, volume:.2} as const
    expect(isPersonalStyle(profile)).toBe(true)
    expect(personalStyle(profile)).not.toHaveProperty('volume')
    for (const bad of [null, {}, {...profile,surfacePalette:'unknown'}, {...profile,highContrast:1}, {...profile,accentColor:'#x0x0x0'}]) {
      expect(isPersonalStyle(bad)).toBe(false)
    }
  })
})
