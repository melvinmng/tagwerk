FROM node:24-alpine AS dashboard
WORKDIR /work
COPY dashboard/package*.json ./
RUN npm ci --ignore-scripts --no-audit --no-fund
COPY dashboard/ ./
RUN npm run build

FROM python:3.13-slim AS service
WORKDIR /srv
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
COPY requirements.txt .
RUN pip install --no-cache-dir --only-binary=:all: --require-hashes -r requirements.txt \
    && mkdir /status && chown 10001:10001 /status
COPY telemetry/ telemetry/
USER 10001:10001
CMD ["python", "-m", "telemetry.server"]

FROM service AS report
COPY --from=dashboard /work/dist /srv/dist
