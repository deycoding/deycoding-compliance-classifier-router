FROM python:3.10-slim

WORKDIR /opt/agent

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY agent.py .
COPY config.py .

ENV CLASSIFIER_URL=https://classifier-alb-dns/route

EXPOSE 8001

HEALTHCHECK --interval=30s --timeout=10s --start-period=10s \
  CMD curl -f http://localhost:8001/health || exit 1

CMD ["uvicorn", "agent:app", "--host", "0.0.0.0", "--port", "8001", "--workers", "1"]
