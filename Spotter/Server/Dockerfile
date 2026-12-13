FROM node:22-alpine
WORKDIR /app
COPY server.js ./
ENV PORT=8080
EXPOSE 8080
# Runs as root so it can write to the mounted data disk.
CMD ["node", "server.js"]
