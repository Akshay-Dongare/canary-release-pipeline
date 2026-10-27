// eslint.config.js

const js = require('@eslint/js');
const globals = require('globals');
const security = require('eslint-plugin-security');
const noUnsanitized = require('eslint-plugin-no-unsanitized');
const sonarjs = require('eslint-plugin-sonarjs');

module.exports = [
	{ ignores: ['coverage/'] },
	js.configs.recommended,
	security.configs.recommended,
	noUnsanitized.configs.recommended,
	sonarjs.configs.recommended,
	{
		files: ['**/*.js'],
		ignores: ['public/**'],
		languageOptions: { sourceType: 'commonjs', globals: globals.node },
	},
	{
		files: ['test/**/*.js'],
		languageOptions: { globals: globals.jest },
	},
	// The page loads axios from a CDN as a classic script.
	{
		files: ['public/**/*.js'],
		languageOptions: {
			sourceType: 'script',
			globals: { ...globals.browser, axios: 'readonly' },
		},
	},
];
