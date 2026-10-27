// test/reporter.js

// Prints one `ok` or `FAIL` line per test, the lines scripts/ci/run-suite.sh counts for the job
// summary, with each failure's message indented beneath it so it is not counted.
const indent = (text) => text.replace(/^/gm, '    ');

class OkFailReporter {
	onTestResult(test, testResult) {
		const file = test.path.replace(`${process.cwd()}/`, '');
		if (testResult.testExecError) {
			process.stdout.write(`FAIL ${file}\n${indent(testResult.testExecError.message)}\n`);
		}
		for (const result of testResult.testResults) {
			if (result.status === 'passed') process.stdout.write(`ok   ${result.fullName}\n`);
			if (result.status === 'failed') {
				process.stdout.write(`FAIL ${result.fullName}\n`);
				for (const message of result.failureMessages) process.stdout.write(`${indent(message)}\n`);
			}
		}
	}
}

module.exports = OkFailReporter;
