FROM nginx:1.25-alpine

# Remove default config
RUN rm /etc/nginx/conf.d/default.conf

# Copy our main config (conf.d/ is volume-mounted at runtime so env configs are live)
COPY nginx.conf /etc/nginx/nginx.conf

EXPOSE 80
