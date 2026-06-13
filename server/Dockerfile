FROM nvidia/cuda:12.2.0-runtime-ubuntu22.04

RUN apt-get update && apt-get install -y python3 python3-pip curl && rm -rf /var/lib/apt/lists/*

WORKDIR /opt/model

COPY requirements.txt .
RUN pip3 install --no-cache-dir -r requirements.txt

COPY bert_110m_classifier.pt .
COPY wikipedia_tokenizer.json .
COPY server.py .

ENV MODEL_PATH=/opt/model/bert_110m_classifier.pt
ENV TOKENIZER_PATH=/opt/model/wikipedia_tokenizer.json

EXPOSE 8000

HEALTHCHECK --interval=30s --timeout=10s --start-period=60s \
  CMD curl -f http://localhost:8000/health || exit 1

CMD ["uvicorn", "server:app", "--host", "0.0.0.0", "--port", "8000", "--workers", "1"]
