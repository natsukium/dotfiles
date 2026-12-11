{ caddy }:
let
  version = "v0.2.4";
in
caddy.withPlugins {
  plugins = [ "github.com/caddy-dns/cloudflare@${version}" ];
  hash = "sha256-rpvV/CHi6aqTqJbMtoSDuOUIENkhOdXwbOiXtOkJEmw=";
}
