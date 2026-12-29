FROM python:3.12-slim

RUN apt-get update \
    && apt-get install -y --no-install-recommends ffmpeg curl unzip \
    && curl -fsSL https://deno.land/install.sh | DENO_INSTALL=/usr/local sh \
    && rm -rf /var/lib/apt/lists/*

RUN mkdir -p /opt/bgutil-ytdlp-pot-provider \
    && curl -fsSL https://github.com/Brainicism/bgutil-ytdlp-pot-provider/archive/refs/tags/2.0.2.tar.gz \
        -o /tmp/bgutil-ytdlp-pot-provider.tar.gz \
    && tar -xzf /tmp/bgutil-ytdlp-pot-provider.tar.gz \
        -C /opt/bgutil-ytdlp-pot-provider --strip-components=1 \
    && rm /tmp/bgutil-ytdlp-pot-provider.tar.gz \
    && cd /opt/bgutil-ytdlp-pot-provider/server \
    && deno install --allow-scripts=npm:canvas --frozen

WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY app.py .

EXPOSE 8080

CMD ["uvicorn", "app:app", "--host", "0.0.0.0", "--port", "8080"]
