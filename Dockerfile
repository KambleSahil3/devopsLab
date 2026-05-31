# Stage 1
FROM node:24-alpine3.23 AS builder

RUN npm install -g pnpm --ignore-scripts
WORKDIR /app

COPY package*.json ./
RUN pnpm i --frozen-lockfile --ignore-scripts

COPY . .
RUN pnpm run build
RUN pnpm prune --prod

# Stage 2
FROM node:24-alpine3.23 AS runtime

ENV NODE_ENV=production

WORKDIR /app

# Create a non-root user
RUN addgroup -g 1001 -S appgroup \
    && adduser -S appuser -u 1001 -G appgroup

COPY --from=builder /app/dist ./dist
COPY --from=build /app/libs/ ./libs/
COPY --from=build /app/node_modules ./node_modules

RUN chown -R appuser:appgroup /app
USER appuser

EXPOSE 3000

CMD ["node", "dist/index.js"]