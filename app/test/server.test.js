
// test/server.test.js

const { spawn, spawnSync } = require('child_process');
const net = require('net');
const path = require('path');
const chai = require('chai');

const expect = chai.expect;
const appDir = path.join(__dirname, '..');

describe('Starting the server', () => {
	let server;

	// Wait for the exit, so the next test finds port 3000 free.
	afterEach(async () => {
		if (server && server.exitCode === null) {
			const exited = new Promise((resolve) => server.once('exit', resolve));
			server.kill();
			await exited;
		}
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

	it('should fail when port 3000 is taken', async () => {
		const blocker = net.createServer();
		await new Promise((resolve) => blocker.listen(3000, resolve));
		try {
			const result = spawnSync(process.execPath, ['app.js'], { cwd: appDir, timeout: 5000, encoding: 'utf8' });
			expect(result.status).to.equal(1);
			expect(result.stderr).to.include('EADDRINUSE');
			expect(result.stdout).to.not.include('Server started');
		} finally {
			await new Promise((resolve) => blocker.close(resolve));
		}
	});
});
