'use strict';

// Jest settings for the app's tests: mocks are cleared between tests, and every run writes a
// coverage report.
module.exports = {
	clearMocks: true,
	collectCoverage: true,
	coverageDirectory: 'coverage',
	coverageProvider: 'v8',
};
