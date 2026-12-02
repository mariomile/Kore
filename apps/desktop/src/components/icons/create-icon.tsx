import type { CSSProperties, ReactElement, ReactNode, Ref, SVGProps } from 'react'

export interface IconProps extends Omit<SVGProps<SVGSVGElement>, 'ref'> {
  /**
   * Pixel size of the square glyph. Defaults to `24`, which any `size-*`
   * utility on `className` overrides — presentation attributes lose to
   * every class.
   */
  size?: number | string
  /**
   * Stroke weight on the 24px grid. Defaults to {@link ICON_STROKE_WIDTH};
   * raise it for glyphs that have to hold up against bold text or a filled
   * surface. On iPhone the same ratio scales the fixed drawn weight instead
   * (see {@link createIcon}).
   */
  strokeWidth?: number
  ref?: Ref<SVGSVGElement>
}

/**
 * The stroke every glyph draws at on its 24px grid. Solar ships a `1.5`
 * hairline, which at the 14–16px the chrome renders icons at comes out under
 * a pixel and reads fainter than the label beside it; `2` gives the glyph the
 * same presence as the text (Mario, 2026-11-30: "darei più peso alle icone").
 */
export const ICON_STROKE_WIDTH = 2

/**
 * The custom property that carries a call site's `strokeWidth` as a ratio of
 * {@link ICON_STROKE_WIDTH}. The iPhone stylesheet draws every glyph at one
 * fixed weight in points (`--icon-stroke`, `styles/index.css`) whatever its
 * size, so a grid value means nothing there; the ratio keeps an emphasised
 * glyph exactly as much heavier as it is on the Mac.
 */
const STROKE_SCALE_PROPERTY = '--icon-stroke-scale'

/** Every icon exported from `@/components/icons` has this signature. */
export type Icon = (props: IconProps) => ReactElement

/**
 * Wraps a glyph body in the shared `<svg>` shell.
 *
 * The shell owns `fill`, `stroke`, and `strokeWidth` so a call site can
 * override any of them on the element itself: bodies are generated (and
 * hand-drawn) without those attributes precisely so they inherit.
 *
 * @param name - Component name, used for the debug label and the CSS hook.
 * @param body - The glyph's SVG children, drawn on a 24×24 grid.
 */
export function createIcon(name: string, body: ReactNode): Icon {
  const baseClassName = cssClass(name)
  function IconComponent({
    size = 24,
    className,
    strokeWidth = ICON_STROKE_WIDTH,
    style,
    ...props
  }: IconProps): ReactElement {
    // Only an explicit weight sets the ratio: a default glyph leaves it unset
    // so a parent's ratio (the active iPhone tab) still reaches it.
    const strokeScale = strokeWidth / ICON_STROKE_WIDTH
    return (
      <svg
        xmlns="http://www.w3.org/2000/svg"
        viewBox="0 0 24 24"
        width={size}
        height={size}
        fill="none"
        stroke="currentColor"
        strokeWidth={strokeWidth}
        style={
          strokeScale === 1
            ? style
            : ({ [STROKE_SCALE_PROPERTY]: String(strokeScale), ...style } as CSSProperties)
        }
        className={className === undefined ? baseClassName : `${baseClassName} ${className}`}
        {...props}
      >
        {body}
      </svg>
    )
  }
  IconComponent.displayName = name
  return IconComponent
}

/**
 * The stable class an icon carries (`icon icon-chevron-right`), so styles and
 * tests can target a glyph without reaching for a test id.
 */
function cssClass(name: string): string {
  return `icon icon-${name.replaceAll(/([a-z0-9])([A-Z])/g, '$1-$2').toLowerCase()}`
}
