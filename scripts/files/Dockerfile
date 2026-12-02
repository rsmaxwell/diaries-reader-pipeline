FROM eclipse-temurin:25-jre-alpine

ARG VERSION=unknown
ARG BUILD_DATE=unknown
ARG VCS_REF=unknown
ARG SOURCE_URL=unknown

LABEL org.opencontainers.image.title="diaries-reader" \
      org.opencontainers.image.description="Read-only HTTP projection of the canonical Diaries retained MQTT model" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.created="${BUILD_DATE}" \
      org.opencontainers.image.revision="${VCS_REF}" \
      org.opencontainers.image.source="${SOURCE_URL}"

WORKDIR /opt/diaries-reader

RUN addgroup -S diaries \
    && adduser -S -G diaries -h /opt/diaries-reader diaries \
    && mkdir -p /config \
    && chown diaries:diaries /config

COPY diaries-reader/build/libs/diaries-reader-*-fat.jar /opt/diaries-reader/diaries-reader.jar

USER diaries
EXPOSE 8082

HEALTHCHECK --interval=10s --timeout=5s --start-period=20s --retries=12 \
    CMD wget --quiet --spider http://127.0.0.1:8082/health/ready || exit 1

ENTRYPOINT ["java", "-jar", "/opt/diaries-reader/diaries-reader.jar"]
CMD ["--config", "/config/diaries-reader.json"]
