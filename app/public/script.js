'use strict';

// Fills the menu from GET /coffees. Each Order button places an order for one of that coffee.
const menu = document.getElementById('menu');

async function order(coffee) {
	try {
		const { data } = await axios.post('/order', { coffeeId: coffee.id, quantity: 1 });
		alert(`Ordered ${data.coffeeName}! Total: $${data.total}`);
	} catch (error) {
		console.error('The order failed:', error);
		alert('Error placing order.');
	}
}

function addToMenu(coffee) {
	const item = document.createElement('li');
	item.textContent = `${coffee.name} - $${coffee.price} `;
	const button = document.createElement('button');
	button.type = 'button';
	button.textContent = 'Order';
	button.addEventListener('click', () => order(coffee));
	item.append(button);
	menu.append(item);
}

axios.get('/coffees').then(({ data }) => data.forEach(addToMenu));
