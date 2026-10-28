// metrics.js

const client = require('@prometheus-io/client');

// The metric contract in monitoring/README.md: one histogram with the client's default buckets.
// Prometheus adds the track label from the scrape target, so the app never knows it.
const register = new client.Registry();
const requestDuration = new client.Histogram({
	name: 'http_request_duration_seconds',
	help: 'Time to answer an HTTP request, by method, route template, and status.',
	labelNames: ['method', 'route', 'status'],
	registers: [register],
});

// Times every request that reaches it. A request no route handles is "unmatched", so a scan
// of random paths cannot grow the number of series.
function observeRequests(req, res, next) {
	const end = requestDuration.startTimer();
	res.on('finish', () => {
		const route = req.route ? `${req.baseUrl}${req.route.path}` : 'unmatched';
		end({ method: req.method, route, status: String(res.statusCode) });
	});
	next();
}

async function serveMetrics(req, res) {
	res.set('Content-Type', register.contentType);
	res.end(await register.metrics());
}

module.exports = { observeRequests, serveMetrics };
