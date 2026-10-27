
// test/metrics.test.js

const request = require('supertest');
const chai = require('chai');
const app = require('../app');

const expect = chai.expect;
const COUNT = 'http_request_duration_seconds_count';

// Every series of one metric in the /metrics text, as its labels and value.
async function series(name) {
	const res = await request(app).get('/metrics');
	return res.text.split('\n').flatMap((line) => {
		const match = /^(\w+)\{(.*)\} (\S+)$/.exec(line);
		if (match?.[1] !== name) return [];
		// Labels read name="value",name="value"; none of the app's values hold a quote or comma.
		const pairs = match[2].slice(0, -1).split('",').map((pair) => pair.split('="'));
		return [{ labels: Object.fromEntries(pairs), value: Number(match[3]) }];
	});
}

// The value of the series whose labels are exactly these, or 0 before its first observation.
async function sample(name, labels) {
	const wanted = JSON.stringify(Object.entries(labels).sort());
	const found = (await series(name)).find((s) => JSON.stringify(Object.entries(s.labels).sort()) === wanted);
	return found ? found.value : 0;
}

describe('GET /metrics', () => {
	it('should answer in the Prometheus text format', async () => {
		const res = await request(app).get('/metrics');
		expect(res.statusCode).to.equal(200);
		expect(res.headers['content-type']).to.match(/^text\/plain/);
		expect(res.text).to.include('# TYPE http_request_duration_seconds histogram');
	});

	it('should count a request by method, route template, and status', async () => {
		const labels = { method: 'GET', route: '/coffees', status: '200' };
		const before = await sample(COUNT, labels);
		await request(app).get('/coffees');
		expect(await sample(COUNT, labels)).to.equal(before + 1);
	});

	it('should label a route by its template, not the URL it was called with', async () => {
		const labels = { method: 'GET', route: '/coffees', status: '200' };
		const before = await sample(COUNT, labels);
		await request(app).get('/coffees?size=large');
		expect(await sample(COUNT, labels)).to.equal(before + 1);
		const routes = (await series(COUNT)).map((s) => s.labels.route);
		expect(routes).to.not.include('/coffees?size=large');
	});

	it('should count placed and refused orders apart', async () => {
		const placed = { method: 'POST', route: '/order', status: '201' };
		const refused = { method: 'POST', route: '/order', status: '400' };
		const before = [await sample(COUNT, placed), await sample(COUNT, refused)];
		await request(app).post('/order').send({ coffeeId: 1, quantity: 1 });
		await request(app).post('/order').send({ coffeeId: 999, quantity: 1 });
		expect([await sample(COUNT, placed), await sample(COUNT, refused)]).to.deep.equal([before[0] + 1, before[1] + 1]);
	});

	it('should label a path no route matches as unmatched, never by the path', async () => {
		const labels = { method: 'GET', route: 'unmatched', status: '404' };
		const before = await sample(COUNT, labels);
		await request(app).get('/no/such/coffee');
		expect(await sample(COUNT, labels)).to.equal(before + 1);
		const routes = (await series(COUNT)).map((s) => s.labels.route);
		expect(routes).to.not.include('/no/such/coffee');
	});

	it('should not count its own scrapes', async () => {
		await request(app).get('/metrics');
		const routes = (await series(COUNT)).map((s) => s.labels.route);
		expect(routes).to.not.include('/metrics');
	});

	it('should use the default buckets the metric contract names', async () => {
		await request(app).get('/coffees');
		const bounds = (await series('http_request_duration_seconds_bucket'))
			.filter((s) => s.labels.route === '/coffees' && s.labels.status === '200')
			.map((s) => s.labels.le);
		expect(bounds).to.deep.equal(['0.005', '0.01', '0.025', '0.05', '0.1', '0.25', '0.5', '1', '2.5', '5', '10', '+Inf']);
	});
});
