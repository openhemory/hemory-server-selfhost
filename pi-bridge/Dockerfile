FROM node:20-slim
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --production
COPY server.mjs ./
EXPOSE 3100
CMD ["node", "server.mjs"]
