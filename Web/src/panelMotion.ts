import { useCallback, useLayoutEffect, useRef } from 'react'

const moving = '.scene-motion, .model-header > .capsule, [data-renderer] > .capsule'

// Capture the *visible* positions before React swaps constraints, including any
// partial slide. The panel library only ever sees the final, usable layout.
export function usePanelMotion() {
  const before = useRef(new Map<HTMLElement, DOMRect>())
  const running = useRef(new Set<Animation>())
  useLayoutEffect(() => {
    const animations = running.current
    const positions = before.current
    function reset() {
      for (const animation of animations) animation.cancel()
      animations.clear()
      positions.clear()
    }
    const reduced = matchMedia('(prefers-reduced-motion: reduce)')
    const controller = new AbortController()
    const options = { signal: controller.signal, capture: true }
    window.addEventListener('resize', reset, options)
    window.addEventListener('keydown', reset, options)
    reduced.addEventListener('change', reset, options)
    window.addEventListener(
      'click',
      (event) => {
        positions.clear()
        if (
          !event.detail ||
          reduced.matches ||
          !(event.target instanceof Element) ||
          !event.target.closest('[data-pane-toggle], #toggle-chat')
        )
          return
        for (const node of document.querySelectorAll<HTMLElement>(moving)) {
          positions.set(node, node.getBoundingClientRect())
        }
      },
      options,
    )
    return () => {
      controller.abort()
      reset()
    }
  }, [])
  return useCallback(() => {
    const positions = before.current
    if (!positions.size) return
    const pane = Array.from(document.querySelectorAll<HTMLElement>('.pane')).find((node) =>
      slide(node),
    )
    const transition = pane && slide(pane)
    if (!pane || !transition?.effect) {
      positions.clear()
      return
    }
    const animations = running.current
    for (const animation of animations) animation.cancel()
    animations.clear()
    const { activeDuration } = transition.effect.getComputedTiming()
    const easing = getComputedStyle(pane).getPropertyValue('--pane-ease').trim()
    function move(node: HTMLElement, x: number, y: number, scale = 1) {
      if (!x && !y && scale === 1) return
      const animation = node.animate(
        [{ transform: `translate(${x}px, ${y}px) scale(${scale})` }, { transform: 'none' }],
        { duration: Number(activeDuration), easing },
      )
      if (transition?.startTime != null) animation.startTime = transition.startTime
      animations.add(animation)
      const remove = () => animations.delete(animation)
      void animation.finished.then(remove, remove)
    }
    const targets = Array.from(positions.keys())
      .filter((node) => node.isConnected)
      .map((node) => ({ node, rect: node.getBoundingClientRect() }))
    const handle = document.getElementById(
      pane.classList.contains('inspector') ? 'resize-inspector' : 'resize-sidebar',
    )
    const offset = new DOMMatrixReadOnly(getComputedStyle(pane).transform).m41
    if (handle) move(handle, offset, 0)
    for (const { node, rect } of targets) {
      const old = positions.get(node)!
      if (!rect.width || !old.width) continue
      const scene = node.classList.contains('scene-motion')
      const scale = scene ? Math.min(old.width, old.height) / Math.min(rect.width, rect.height) : 1
      // Match the projected camera anchor even after the user pans off center.
      const [ox, oy] = scene
        ? getComputedStyle(node).transformOrigin.split(' ').map(parseFloat)
        : [rect.width / 2, rect.height / 2]
      move(
        node,
        old.x - rect.x + (old.width / rect.width - 1) * ox,
        old.y - rect.y + (old.height / rect.height - 1) * oy,
        scale,
      )
    }
    positions.clear()
  }, [])
}

function slide(pane: HTMLElement) {
  return pane
    .getAnimations()
    .find((a) => 'transitionProperty' in a && a.transitionProperty === 'transform')
}
