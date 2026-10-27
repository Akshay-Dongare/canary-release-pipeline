# The coffee app. The first stage installs only the locked runtime packages; the second copies
# them and the app's source, and runs as the image's unprivileged node user.
FROM node:24.22.1-alpine AS deps
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --no-audit --no-fund --no-update-notifier

FROM node:24.22.1-alpine
ENV NODE_ENV=production
WORKDIR /app
COPY --from=deps /app/node_modules ./node_modules
COPY package.json app.js data.js metrics.js ./
COPY public ./public
USER node
EXPOSE 3000
# ansible/canary.yml starts each track with `compose up --wait`, which waits for this to pass.
HEALTHCHECK --interval=5s --timeout=2s --retries=3 \
  CMD ["wget", "-q", "-O", "/dev/null", "http://127.0.0.1:3000/health"]
CMD ["node", "app.js"]
