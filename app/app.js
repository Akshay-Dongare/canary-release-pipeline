'use strict';

// The coffee ordering API: the menu, placing an order, and the orders placed so far.

const path = require('path');
const express = require('express');
const store = require('./data');
const { observeRequests, serveMetrics } = require('./metrics');

const PORT = 3000;
const app = express();

app.disable('x-powered-by');
// Scrapes and health checks are answered before the timer starts, so they are never counted.
app.get('/metrics', serveMetrics);
app.get('/health', (req, res) => {
	res.json({ status: 'ok' });
});
app.use(observeRequests);
// Release 0.1.4 only: every counted request waits 100ms, so the canary gate rolls it back on p95.
app.use((req, res, next) => setTimeout(next, 100));
app.use(express.json());
app.use(express.static(path.join(__dirname, 'public')));

app.get('/coffees', (req, res) => {
	res.json(store.listCoffees());
});

app.post('/order', (req, res) => {
	// Express 5 leaves req.body undefined when the request carries no JSON.
	const { coffeeId, quantity } = req.body ?? {};

	const coffee = store.findCoffee(coffeeId);
	if (!coffee) {
		return res.status(400).json({ error: 'Invalid coffee ID' });
	}

	// A missing, fractional, zero, or negative quantity would total NaN or a negative price.
	if (!Number.isInteger(quantity) || quantity < 1) {
		return res.status(400).json({ error: 'Invalid quantity' });
	}

	res.status(201).json(store.placeOrder(coffee, quantity));
});

app.get('/orders', (req, res) => {
	res.json(store.listOrders());
});

// Listen only when run as `node app.js`, so tests can load the app without opening the port.
if (require.main === module) {
	// Express 5 hands a failed listen, such as a taken port, to this callback.
	app.listen(PORT, (error) => {
		if (error) throw error;
		console.log(`Server started: http://localhost:${PORT}`);
	});
}

module.exports = app;
