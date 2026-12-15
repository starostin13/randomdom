FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /app
COPY app.py /app/app.py
RUN mkdir -p /data && chown 10001:10001 /data

USER 10001:10001
EXPOSE 8765
CMD ["python", "app.py", "--host", "0.0.0.0", "--database", "/data/todos.sqlite3"]