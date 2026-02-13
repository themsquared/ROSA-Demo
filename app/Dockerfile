FROM python:3.12-slim

WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY rds_connect.py .

# Default: run once. Set LOOP_INTERVAL_SEC for long-running Deployment.
ENV LOOP_INTERVAL_SEC=""
CMD ["python", "-u", "rds_connect.py"]
