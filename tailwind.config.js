const defaultTheme = require('tailwindcss/defaultTheme')

// DataMust Cloud: square, flat, one royal accent. Only "full" stays round (avatars, radios, dots).
module.exports = {
  theme: {
    borderRadius: {
      none: '0px',
      sm: '0px',
      DEFAULT: '0px',
      md: '0px',
      lg: '0px',
      xl: '0px',
      '2xl': '0px',
      '3xl': '0px',
      full: '9999px'
    },
    extend: {
      fontFamily: {
        sans: ['Figtree', ...defaultTheme.fontFamily.sans],
        display: ['Newsreader', 'Georgia', 'serif']
      }
    }
  },
  plugins: [
    require('daisyui')
  ],
  daisyui: {
    themes: [
      {
        docuseal: {
          'color-scheme': 'light',
          primary: '#1F5FAF',
          'primary-focus': '#174C8E',
          'primary-content': '#FFFFFF',
          secondary: '#F0F2F7',
          accent: '#EDC2E7',
          neutral: '#1F5FAF',
          'neutral-focus': '#174C8E',
          'neutral-content': '#FFFFFF',
          'base-100': '#F7F8FB',
          'base-200': '#FFFFFF',
          'base-300': '#DCE0E8',
          'base-content': '#111827',
          '--rounded-btn': '0px',
          '--rounded-box': '0px',
          '--tab-border': '2px',
          '--tab-radius': '0px'
        }
      }
    ]
  }
}
