# Changelog

- 2026-12-03 **1.0.5**
    - A push cancels the running pipeline of an earlier commit of the same branch; a pipeline started by hand is never cancelled
    - The image tests build the image under a tag of their own for the checkout, under its lock, and remove it afterwards; their containers carry the owner of the checkout and an absent interpreter counts only with status 127
    - The image carries the latest release of the plugin «OpenID Connect Generic Client» and loads it when `WORDPRESS_OIDC_CLIENT_ID` is set; `WORDPRESS_OIDC_CLIENT_SECRET_FILE`, `WORDPRESS_OIDC_ISSUER`, `WORDPRESS_OIDC_LOGIN_URL`, `WORDPRESS_OIDC_TOKEN_URL`, `WORDPRESS_OIDC_USERINFO_URL`, `WORDPRESS_OIDC_LOGOUT_URL`, `WORDPRESS_OIDC_JWKS_URL`, `WORDPRESS_OIDC_SCOPE`, `WORDPRESS_OIDC_LOGIN_TYPE`, `WORDPRESS_OIDC_CREATE_USER`, `WORDPRESS_OIDC_LINK_BY_EMAIL`, `WORDPRESS_OIDC_PKCE`, `WORDPRESS_OIDC_ALLOW_INTERNAL_IDP`, `WORDPRESS_OIDC_DISCOVERY_TTL` and `WORDPRESS_OIDC_DISCOVERY_TIMEOUT` configure it and show as fixed on its settings page, the client secret masked. Without the client id the site is unchanged. A JWKS address is required. The discovery document is fetched only by the requests that need it, by one at a time, and an identity provider that does not answer holds up one request a minute. A copy of the plugin that the site has active stays in use. The README describes the settings, the redirect address and the trade-offs
    - A discovery document with a value that is no string, a plugin file or method that the downloaded release lacks, and an address with an upper-case scheme no longer break the site: the first two leave OpenID Connect off or unscheduled and are named in the container log, the third is accepted; the request for the discovery document follows no redirect
    - The documentation names the keys and salts and that the database password has no default, and in the example `BIND_ADDRESS` limits the port of nginx to one address of the host; without it the port stays on every address, as before

- 2026-10-23 **1.0.4**
    - The config contract no longer fails at random: the check of `MAX_CHILDREN` piped `php-fpm -tt` into `grep -q`, which failed whenever `grep` stopped reading first and php-fpm died on the closed pipe

- 2026-10-22 **1.0.3**
    - Session upload progress and fatal error backtraces stay off and locked, as the base image sets them against CVE-2026-109618 and CVE-2026-109619, and the test suite proves it in the image itself

- 2026-10-22 **1.0.2**
    - REST URLs handed to the browser carry the external address also when `NGINX_HOST` names another internal host; before, they kept the internal host unless it was `wordpress-nginx:8080`
    - `WORDPRESS_DEBUG` accepts `all` again, which writes the WordPress debug log, and `display`, which sends errors to the container log; both had silently switched debugging off
    - An unknown `WORDPRESS_DEBUG` value is named in the container log
    - `WORDPRESS_DISALLOW_FILE_MODS` (default `false`) forbids installing and updating plugins, themes and language packs from the administration
    - `WORDPRESS_MEMORY_LIMIT` sets the memory WordPress asks for; unset, WordPress keeps its own limit

- 2026-09-26 **1.0.1**
    - An installation without its own keys and salts gets random ones on the first start, as documented; the image had set all eight to the same fixed value, so login cookies of every such installation could be forged with it
    - The database password has no default any more: without `WORDPRESS_DB_PASSWORD` the connection fails at once instead of coming up on the publicly known password `wordpress`
    - The image is published for amd64 and arm64 under one tag, built, tested and published automatically on every change and every week
