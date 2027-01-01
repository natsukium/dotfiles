{ caddy }:
let
  # renovate: datasource=go depName=github.com/caddy-dns/cloudflare
  version = "v0.2.4";
in
caddy.withPlugins {
  plugins = [ "github.com/caddy-dns/cloudflare@${version}" ];
  hash = "sha256-i43rOra4tvTQJzl9Zw+yQTLYwt37XxJWzsU9YG9Jev8=";
}
