# Python linters for CI, pinned in requirements.txt to the versions used locally.
FROM python:3.13.17-slim
COPY requirements.txt /tmp/requirements.txt
RUN pip install --no-cache-dir -r /tmp/requirements.txt
