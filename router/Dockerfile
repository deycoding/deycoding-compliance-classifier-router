FROM python:3.10-slim

WORKDIR /opt/router

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY router.py .
COPY config.py .

ENV AGENT_URL=https://agent-alb-dns/classify

EXPOSE 8002

HEALTHCHECK --interval=30s --timeout=10s --start-period=10s \
  CMD curl -f http://localhost:8002/health || exit 1

CMD ["uvicorn", "router:app", "--host", "0.0.0.0", "--port", "8002", "--workers", "1"]
