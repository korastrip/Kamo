# Caddy in front of %{name}: automatic HTTPS, compression, then the app.
# Replace example.com with your domain and point its DNS at the server.
#   caddy run --config Caddyfile
example.com {
	encode zstd gzip

	reverse_proxy 127.0.0.1:3333 {
		# The app reads the client address from X-Forwarded-For.
		header_up X-Forwarded-Proto {scheme}
	}

	log {
		output file /var/log/caddy/%{name}.log
	}
}
