// k6 traffic for releases, run by drive-traffic.sh: every virtual user lists the coffees and
// places an order, over and over, on the app's routes.
import http from "k6/http";
import { check } from "k6";

const base = __ENV.BASE_URL || "http://127.0.0.1";

export const options = {
  vus: Number(__ENV.VUS || 4),
  duration: __ENV.DURATION || "30s",
  // Enforced on staging; a canary window runs with --no-thresholds, since the gate judges it.
  thresholds: {
    http_req_failed: ["rate<0.01"],
    http_req_duration: ["p(95)<500"],
    checks: ["rate>0.99"],
  },
};

export default function () {
  const coffees = http.get(`${base}/coffees`, { tags: { route: "/coffees" } });
  check(coffees, { "GET /coffees answered 200": (r) => r.status === 200 });

  const order = http.post(`${base}/order`, JSON.stringify({ coffeeId: 1, quantity: 1 }), {
    headers: { "Content-Type": "application/json" },
    tags: { route: "/order" },
  });
  check(order, { "POST /order answered 201": (r) => r.status === 201 });
}
