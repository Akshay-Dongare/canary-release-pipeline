FROM python:3.13.17-alpine
ARG STANDIN_VERSION=0.0.0
ARG LATENCY_SECONDS=0
ENV STANDIN_VERSION=${STANDIN_VERSION} LATENCY_SECONDS=${LATENCY_SECONDS}
COPY app.py /app/app.py
USER nobody
EXPOSE 3000
HEALTHCHECK --interval=5s --timeout=2s --retries=3 \
  CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:3000/health', timeout=2)"]
CMD ["python", "/app/app.py"]
