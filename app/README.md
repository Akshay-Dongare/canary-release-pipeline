# App

The coffee ordering service the pipeline ships: Node.js and Express on port 3000, with its
data held in memory.

- `GET /coffees` lists the coffees, such as `{"id": 1, "name": "Latte", "price": 5}`.
- `POST /order` with `{"coffeeId": 1, "quantity": 2}` places an order and answers 201 with its
  `orderId` and `total`. An unknown or missing coffee ID answers 400, and so does a quantity that
  is not a positive whole number.
- `GET /orders` lists the orders placed since the process started.
- `/` serves a page that lists the coffees and orders one per click.
- `GET /metrics` answers Prometheus's scrapes (see Metrics below).
- `GET /health` answers `{"status": "ok"}` for the image's health check.

Nothing persists, so the stable and canary tracks each keep their own orders.

## Metrics

[`metrics.js`](metrics.js) meets the contract in
[`monitoring/README.md`](../monitoring/README.md): one `http_request_duration_seconds`
histogram, labelled `method`, `route`, and `status`, with the client's default buckets. `route` is
the route template, so `GET /coffees?size=large` counts as `/coffees`, and a request no route
handles, a static file or a 404, counts as `unmatched`. `/metrics` answers before the timer
starts, so scrapes are not counted. The app never learns its track; Prometheus adds it from
the scrape target.

The client is `@prometheus-io/client`, the package published as `prom-client` until npm marked
that name deprecated.

## Run and test

From the repository root, with Node.js 22.13 or later:

```bash
npm --prefix app ci
```

```bash
npm --prefix app start
```

```bash
npm --prefix app test
```

The tests send requests with supertest and assert with chai under Jest, which writes coverage
to `app/coverage/`. `app.js` listens only when run as `node app.js`, so the tests load it
without opening port 3000; `test/server.test.js` starts it as a child process to check that it
answers on 3000 and exits 1 when the port is taken. Those child processes are why coverage
misses the listen block. CI's Test job runs the suite first, with
[`test/reporter.js`](test/reporter.js) printing one `ok` or `FAIL` line per test for the job
summary.

```bash
npm --prefix app run lint
```

ESLint 10 reads [`eslint.config.js`](eslint.config.js): ESLint's recommended rules plus the
recommended configs of eslint-plugin-security, eslint-plugin-no-unsanitized, and
eslint-plugin-sonarjs. CI's Lint job runs the same command in `node:24.22.2-alpine`. The
first setup's eslint-plugin-xss is dropped: its rules call context methods ESLint 10 removed.

## Image

[`Dockerfile`](Dockerfile) builds in two stages on `node:24.22.2-alpine`: the first runs
`npm ci --omit=dev` from the lockfile, and the second copies those packages and the app's
source and runs `node app.js` as the image's `node` user (uid 1000). Its health check probes
`GET /health` with BusyBox `wget` every 5 seconds; that route, like `/metrics`, answers before
the request timer, so probes and scrapes are never counted. From the repository root:

```bash
docker build -t coffee-app app
```

```bash
docker run --rm -p 3000:3000 coffee-app
```

CI's Build job checks the image with
[`tests/app-image.test.sh`](../tests/app-image.test.sh) once the tests pass.

## Versions

`package-lock.json` pins every package, and Dependabot proposes updates weekly. Two holds:

- chai stays on 4: 5 and later load only as ES modules, which the tests' `require` cannot load.
- `test-exclude` is overridden to 8.0.0, because `babel-plugin-istanbul` still asks for 7, whose
  `glob` is deprecated. The two releases' code is identical. Drop the override once
  `babel-plugin-istanbul` accepts 8.

`allowScripts` denies the install scripts of `@parcel/watcher` and `unrs-resolver`, which Jest
pulls in. npm 11 skips unreviewed install scripts anyway, and the app needs neither; the denial
keeps CI's `npm ci` quiet. Review a new entry with `npm install-scripts ls` in the CI image.

The page loads axios 1.21.0 from jsDelivr with a sha384 integrity hash, so a changed file is
refused rather than run.
