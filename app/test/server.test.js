
// test/server.test.js

const { spawn, spawnSync } = require('child_process');
const path = require('path');
const chai = require('chai');

const expect = chai.expect;
const appDir = path.join(__dirname, '..');

describe('Starting the server', () => {
	let server;

	afterEach(() => {
		if (server) server.kill();
		server = undefined;
	});

	it('should not listen when the app is only required', () => {
		const result = spawnSync(process.execPath, ['-e', "require('./app')"], { cwd: appDir, timeout: 5000 });
		expect(result.signal).to.be.null;
		expect(result.status).to.equal(0);
	});

	it('should listen on port 3000 when run directly', async () => {
		server = spawn(process.execPath, ['app.js'], { cwd: appDir });
		// The app logs from its listen callback, so the port is open once it prints.
		await new Promise((resolve) => server.stdout.once('data', resolve));
		const res = await fetch('http://127.0.0.1:3000/coffees');
		expect(res.status).to.equal(200);
	});
});
