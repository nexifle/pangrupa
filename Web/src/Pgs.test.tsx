// @vitest-environment jsdom
import { readFileSync, readdirSync } from 'node:fs'
import { afterEach, expect, it } from 'vitest'
import { cleanup, render } from '@testing-library/react'
import { Pgs } from './Pgs'

afterEach(cleanup)

it('keeps every bundled example intact and highlighted', () => {
  const examples = readdirSync('../examples').filter((name) => name.endsWith('.pgs'))
  expect(examples.length).toBeGreaterThan(0)
  const { container, rerender } = render(<Pgs source="" />)
  for (const file of examples) {
    const source = readFileSync('../examples/' + file, 'utf8')
    rerender(<Pgs source={source} />)
    expect(container.textContent, file).toBe(source)
    expect(container.querySelector('.pgs-keyword'), file).not.toBeNull()
  }
})

it('distinguishes ranges, fractions, calls, labels, identifiers and booleans', () => {
  const source =
    'for x2 in 0...2 { let _true = Box(.5,1e-3,2.5E+2).on(Plane.XY) }\nfunc f(i){ return i != false }\nf(0..<3); Circle(radius: 1)'
  const { container } = render(<Pgs source={source} />)
  const tokens = (kind: string) =>
    Array.from(container.querySelectorAll('.pgs-' + kind), (n) => n.textContent)
  expect(tokens('keyword')).toEqual(['for', 'in', 'let', 'func', 'return'])
  expect(tokens('literal')).toEqual(['0', '2', '.5', '1e-3', '2.5E+2', 'false', '0', '3', '1'])
  expect(tokens('type')).toEqual(['Box', 'Plane', 'Circle'])
  expect(tokens('label')).toEqual(['radius'])
  expect(tokens('call')).toEqual(['on', 'f', 'f'])
})

it('renders every streaming prefix losslessly without interpreting HTML or nested delimiters', () => {
  const source = '/* let\n// */ "a\\"//" // <img src=x>\r\n"unfinished\nlet x = 2 /* <script>'
  const { container, rerender } = render(<Pgs source="" />)
  for (let i = 1; i <= source.length; i++) {
    const prefix = source.slice(0, i)
    rerender(<Pgs source={prefix} />)
    expect(container.textContent).toBe(prefix)
    expect(container.querySelector('img,script')).toBeNull()
  }
  expect(container.querySelectorAll('.pgs-comment')).toHaveLength(3)
  expect(container.querySelectorAll('.pgs-string')).toHaveLength(2)
  expect(container.querySelectorAll('.pgs-keyword')).toHaveLength(1)
})

it('bounds markup for dense or oversized input', () => {
  for (const source of ['1 '.repeat(5000), '/*'.repeat(40000)]) {
    const { container } = render(<Pgs source={source} />)
    expect(container.childElementCount).toBe(0)
    expect(container.textContent).toBe(source)
  }
})
