'use strict';

// The menu is fixed and the orders are kept in memory, so each running copy of the app has its
// own orders and loses them when it stops.
const menu = new Map([
	[1, { id: 1, name: 'Latte', price: 5 }],
	[2, { id: 2, name: 'Espresso', price: 3 }],
	[3, { id: 3, name: 'Cappuccino', price: 4 }],
]);
const placed = [];

function listCoffees() {
	return [...menu.values()];
}

// The coffee with this ID, or undefined: only a number on the menu matches.
function findCoffee(id) {
	return menu.get(id);
}

function placeOrder(coffee, quantity) {
	const order = {
		orderId: placed.length + 1,
		coffeeName: coffee.name,
		quantity,
		total: coffee.price * quantity,
	};
	placed.push(order);
	return order;
}

function listOrders() {
	return placed;
}

module.exports = { listCoffees, findCoffee, placeOrder, listOrders };
