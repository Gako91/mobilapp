<!--
  Line icons (24×24 grid, 1.8 stroke) drawn for Mini Notes. They inherit
  the text color; `filled` fills the shape (used by the pin).
-->
<script>
  /**
   * @typedef {'note' | 'plus' | 'tag' | 'search' | 'chevron' | 'pin' | 'edit' | 'trash' | 'clock' | 'share' | 'archive' | 'text' | 'swap' | 'refresh' | 'coins'} IconName
   */

  /** @type {{ name: IconName, size?: number, filled?: boolean }} */
  let { name, size = 18, filled = false } = $props();

  /** @type {Record<IconName, string>} */
  const paths = {
    note: 'M6 3h9l4 4v13a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z M14 3v5h5 M8.5 12.5h7 M8.5 16.5h5',
    plus: 'M12 5v14 M5 12h14',
    tag: 'M3.5 12.6V4.5a1 1 0 0 1 1-1h8.1l8 8a1.4 1.4 0 0 1 0 2l-7.1 7.1a1.4 1.4 0 0 1-2 0z M8.2 8.2h.01',
    search: 'M10.8 18.1a7.3 7.3 0 1 0 0-14.6 7.3 7.3 0 0 0 0 14.6z M20.5 20.5l-4.6-4.6',
    chevron: 'M6 9l6 6 6-6',
    pin: 'M9 3h6l-1 6 4 4v2h-5v6l-1 1-1-1v-6H6v-2l4-4z',
    edit: 'M4 20h4L19 9a2.8 2.8 0 0 0-4-4L4 16z M13.5 6.5l4 4',
    trash: 'M4 7h16 M9.5 7V4.5h5V7 M6.5 7l1 12.5a1 1 0 0 0 1 .9h7a1 1 0 0 0 1-.9l1-12.5 M10 11v6 M14 11v6',
    clock: 'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18z M12 7.5V12l3 2',
    share: 'M12 15V3.5 M7.5 8L12 3.5 16.5 8 M5 13v6a1.5 1.5 0 0 0 1.5 1.5h11A1.5 1.5 0 0 0 19 19v-6',
    archive: 'M3.5 4.5h17v4h-17z M5 8.5v10a1.5 1.5 0 0 0 1.5 1.5h11a1.5 1.5 0 0 0 1.5-1.5v-10 M10 12.5h4',
    text: 'M5 5h14 M5 10h14 M5 15h9 M5 20h6',
    swap: 'M8 4v16 M4 16l4 4 4-4 M16 20V4 M12 8l4-4 4 4',
    refresh: 'M20 5v5h-5 M4 19v-5h5 M19.5 10A8 8 0 0 0 5.6 7.4 M4.5 14a8 8 0 0 0 13.9 2.6',
    coins: 'M9 15a6 6 0 1 0 0-12 6 6 0 0 0 0 12z M15.5 9.2A6 6 0 1 1 9.2 15.6 M9 6.5v5',
  };
</script>

<svg
  class="icon-svg"
  viewBox="0 0 24 24"
  width={size}
  height={size}
  fill={filled ? 'currentColor' : 'none'}
  stroke="currentColor"
  stroke-width="1.8"
  stroke-linecap="round"
  stroke-linejoin="round"
  aria-hidden="true"
  focusable="false"
>
  <path d={paths[name]} />
</svg>
