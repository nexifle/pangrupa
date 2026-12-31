import tseslint from 'typescript-eslint'
export default [
  {
    ignores: [
      'dist/**',
      'coverage/**',
      'playwright-report/**',
      'test-results/**',
      'src/routeTree.gen.ts',
      'src/wasm/generated/**',
    ],
  },
  ...tseslint.configs.recommended,
]
