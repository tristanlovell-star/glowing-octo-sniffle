FROM node:22-alpine
WORKDIR /app
COPY server.js ./
# The signed app and its details, put here by the install workflow just before deploying.
COPY dist ./dist
ENV PORT=8080
EXPOSE 8080
USER node
CMD ["node", "server.js"]
