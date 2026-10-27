
// test/health.test.js

const request = require('supertest');
const chai = require('chai');
const app = require('../app');

const expect = chai.expect;

// The sum of every request count in the /metrics text, so any counted request moves it.
async function requestsCounted() {
	const res = await request(app).get('/metrics');
	return res.text
		.split('\n')
		.filter((line) => line.startsWith('http_request_duration_seconds_count{'))
		.reduce((sum, line) => sum + Number(line.split(' ').pop()), 0);
}

describe('GET /health', () => {
	it('should answer 200 with ok', async () => {
		const res = await request(app).get('/health');
		expect(res.statusCode).to.equal(200);
		expect(res.body).to.deep.equal({ status: 'ok' });
	});

	// The container's health check probes every few seconds; those probes are not traffic.
	it('should not be counted as a request', async () => {
		const before = await requestsCounted();
		await request(app).get('/health');
		expect(await requestsCounted()).to.equal(before);
	});
});
