'use strict';

const request = require('supertest');
const { expect } = require('chai');
const app = require('../app');

describe('Coffee ordering API', () => {
	describe('GET /coffees', () => {
		it('should list the coffees on the menu', async () => {
			const res = await request(app).get('/coffees');
			expect(res.statusCode).to.equal(200);
			expect(res.body.map((coffee) => coffee.name)).to.include('Latte');
		});
	});

	describe('POST /order', () => {
		it('should place an order and answer with its total', async () => {
			const res = await request(app).post('/order').send({ coffeeId: 1, quantity: 2 });
			expect(res.statusCode).to.equal(201);
			expect(res.body).to.include({ coffeeName: 'Latte', quantity: 2, total: 10 });
			expect(res.body).to.have.property('orderId');
		});

		it('should refuse a coffee that is not on the menu', async () => {
			const res = await request(app).post('/order').send({ coffeeId: 999, quantity: 2 });
			expect(res.statusCode).to.equal(400);
		});

		for (const quantity of [undefined, 0, -5, 1.5, '2']) {
			it(`should return an error for a quantity of ${JSON.stringify(quantity)}`, async () => {
				const res = await request(app).post('/order').send({ coffeeId: 1, quantity });
				expect(res.statusCode).to.equal(400);
				expect(res.body).to.deep.equal({ error: 'Invalid quantity' });
			});
		}

		it('should return an error for an order without a JSON body', async () => {
			const res = await request(app).post('/order');
			expect(res.statusCode).to.equal(400);
		});
	});

	describe('GET /orders', () => {
		it('should list the orders placed so far', async () => {
			const res = await request(app).get('/orders');
			expect(res.statusCode).to.equal(200);
			expect(res.body).to.be.an('array');
		});
	});

	describe('Response headers', () => {
		it('should not name the framework', async () => {
			const res = await request(app).get('/coffees');
			expect(res.headers).to.not.have.property('x-powered-by');
		});
	});
});
