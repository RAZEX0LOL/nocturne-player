import { describe, expect, test } from 'bun:test'
import { accentPresets, customAccent, luminance, presetAccent, resolveTheme } from './colors'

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

  test('три палитры дают контраст на кнопке и поверхности в обеих темах', () => {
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
