# Minimalistic Secure PHP-FPM Docker Image for WordPress

This image is about 166MB in size and has no shell, so it is small, fast and secure.

Implements a PHP-FPM WordPress backend based on [mwaeckerlin/php-fpm].

Only used as one part in [mwaeckerlin/wordpress], see there for more information.

This is the most lean and secure image for a PHP WordPress server:
 - extremely small size, minimalistic dependencies
 - no shell, only the server command
 - small attack surface
 - starts as non root user


## Configuration

  - mandatory to change
    - `WORDPRESS_DB_PASSWORD`: DB user password, a strong secret matching your DB. It has no default: without it the database connection fails at once.
  - optional to change
    - `WORDPRESS_DB_USER`: DB user; defaults to `wordpress`, change if you use another user.
    - `WORDPRESS_DB_NAME`: DB name; defaults to `wordpress`, change if your schema differs.
    - `WORDPRESS_DB_HOST`: DB host; defaults to `mysql`, set to your DB host if it is named differently.
    - `WORDPRESS_DB_PORT`: DB port; defaults to `3306`, fits mysql and mariadb, adjust if your DB listens elsewhere.
    - `WORDPRESS_HOME`: Base URL of the wordpress home (optional).
    - `WORDPRESS_SITEURL`: Base URL of the wordpress site (optional).
    - `WORDPRESS_TABLE_PREFIX`: table prefix; default `wp_`, change if you want a custom prefix.
    - `NGINX_HOST`: Internal hostname and port for container-to-container communication (default: `wordpress-nginx:8080`). Used to reroute WordPress's own requests (REST API, WP-Cron, etc.) through the Docker container network instead of external ports. Optional; if unset, the default is used.
    - `WORDPRESS_DEBUG`: debug mode, default `false`; see [mwaeckerlin/wordpress] for the values.
    - `WORDPRESS_DEBUG_LOG`: log file path; setting it switches debug on and writes there.
    - `WORDPRESS_DISALLOW_FILE_MODS`: default `false`, the administrator may install and update plugins, themes and language packs; `true` forbids it.
    - `WORDPRESS_MEMORY_LIMIT`: memory WordPress asks for (`WP_MEMORY_LIMIT`), such as `256M`; default empty, WordPress keeps its own limit.
  - OpenID Connect login, off by default: `WORDPRESS_OIDC_*`, see [OpenID Connect](#openid-connect).
  - inherited from [mwaeckerlin/php-fpm]: `MEMORY_LIMIT` (default `512M`), `UPLOAD_MAX_FILESIZE` (`10G`), `POST_MAX_SIZE` (`100G`), `MAX_FILE_UPLOADS` (`1000`), `MAX_EXECUTION_TIME` (`30`), `MAX_INPUT_TIME` (`60`), `MAX_CHILDREN` (`50`); see there.
  - locked off by [mwaeckerlin/php-fpm] against CVE-2026-109618 and CVE-2026-109619, and not changeable: `session.upload_progress.enabled` and `fatal_error_backtraces`.
  - keys and salts: `WORDPRESS_AUTH_KEY`, `WORDPRESS_SECURE_AUTH_KEY`, `WORDPRESS_LOGGED_IN_KEY`, `WORDPRESS_NONCE_KEY`, `WORDPRESS_AUTH_SALT`, `WORDPRESS_SECURE_AUTH_SALT`, `WORDPRESS_LOGGED_IN_SALT`, `WORDPRESS_NONCE_SALT`; unset, they are generated at random on the first start and kept in `/app/wp-secrets`.

All features are listed in [FEATURES.md](FEATURES.md), all tests in [TESTS.md](TESTS.md); `npm test` runs them.


## OpenID Connect

The login page offers «Login with OpenID Connect» beside the normal login when `WORDPRESS_OIDC_CLIENT_ID` is set. This image carries the latest release of the plugin «OpenID Connect Generic Client» from WordPress.org as of its build and loads it only with that variable, so a site without it stays as it is. The plugin needs no activation, and its settings page in the administration shows every value of the table below as fixed, the client secret masked.

Register the client at the identity provider as an OpenID Connect client with the authorization code flow, a client secret and PKCE, with the redirect address `/wp-admin/admin-ajax.php?action=openid-connect-authorize` of the site, for example `https://blog.example.org/wp-admin/admin-ajax.php?action=openid-connect-authorize`. The scopes are `openid`, `email` and `profile`. The provider has to sign the ID token and publish its keys (JWKS). In Authentik the provider needs an invalidation flow that logs the user out, such as `default-invalidation-flow`; with `default-provider-invalidation-flow` the logout of WordPress ends only the session of the application.

| Variable | Default | Meaning |
| --- | --- | --- |
| `WORDPRESS_OIDC_CLIENT_ID` | empty | Client id at the identity provider; setting it switches OpenID Connect on |
| `WORDPRESS_OIDC_CLIENT_SECRET_FILE` | empty | Path of the file with the client secret, such as `/run/secrets/wordpress_oidc_client_secret`; required with the client id |
| `WORDPRESS_OIDC_ISSUER` | empty | Issuer address, such as `https://login.example.org/application/o/wordpress/`; its discovery document `/.well-known/openid-configuration` supplies the five addresses below, and ID tokens must name the issuer of that document (the address as written when there is none) |
| `WORDPRESS_OIDC_LOGIN_URL` | from the discovery document | Authorization endpoint, to which the browser goes; required unless the issuer supplies it |
| `WORDPRESS_OIDC_TOKEN_URL` | from the discovery document | Token endpoint, which the PHP-FPM container calls; required unless the issuer supplies it |
| `WORDPRESS_OIDC_USERINFO_URL` | from the discovery document | Userinfo endpoint, which the PHP-FPM container calls; without it the claims of the ID token serve |
| `WORDPRESS_OIDC_LOGOUT_URL` | from the discovery document | End-session endpoint; WordPress sends the browser there on logout, so the session at the identity provider ends too |
| `WORDPRESS_OIDC_JWKS_URL` | from the discovery document | Address of the keys that sign the ID token; required unless the issuer supplies it |
| `WORDPRESS_OIDC_SCOPE` | `openid email profile` | Scopes, separated by spaces; `openid` is required |
| `WORDPRESS_OIDC_LOGIN_TYPE` | `button` | `button` shows the link beside the normal login; `auto` sends every visitor of the login page straight to the identity provider |
| `WORDPRESS_OIDC_CREATE_USER` | `true` | A first login creates a WordPress user with the default role of the site; `false` lets only existing users in |
| `WORDPRESS_OIDC_LINK_BY_EMAIL` | `false` | `true` lets a person log in as the existing WordPress user with the same email address |
| `WORDPRESS_OIDC_PKCE` | `true` | The authorization request carries a PKCE challenge |
| `WORDPRESS_OIDC_ALLOW_INTERNAL_IDP` | `false` | `true` lets the PHP-FPM container call an identity provider at a private address, such as a container of the same network; without it the plugin refuses such an address and the login page shows «A valid URL was not provided.» |
| `WORDPRESS_OIDC_DISCOVERY_TTL` | `3600` | Seconds a discovery document counts as fresh |
| `WORDPRESS_OIDC_DISCOVERY_TIMEOUT` | `5` | Seconds the PHP-FPM container waits for the discovery document |

An address given in a variable wins over the discovery document, so an installation can send the browser to the public address of the identity provider and let the PHP-FPM container call an internal one. Only the requests that need the addresses fetch the discovery document: the login page, the return of the identity provider and the settings page of the plugin. One of them refreshes a stale document without blocking the others, which use the stale copy; a refresh that fails waits 60 seconds before the next attempt, so an identity provider that does not answer holds up one request in that time. Without a cached copy, the button is absent for those 60 seconds and the normal login stays. The cache lives in `/tmp` of the PHP-FPM container, which has to be writable. A missing or unreadable secret file, a missing login, token or JWKS address, an address that is no http or https address and a scope without `openid` leave OpenID Connect off and stand in the container log with the name of the variable, so the normal login always works. An unknown login type keeps `button`, and a number of seconds that is no positive whole number keeps its default.

```yaml
services:
  wordpress-php-fpm:
    image: mwaeckerlin/wordpress-php-fpm
    environment:
      WORDPRESS_OIDC_CLIENT_ID: wordpress
      WORDPRESS_OIDC_CLIENT_SECRET_FILE: /run/secrets/wordpress_oidc_client_secret
      WORDPRESS_OIDC_ISSUER: https://login.example.org/application/o/wordpress/
    secrets:
      - wordpress_oidc_client_secret

secrets:
  wordpress_oidc_client_secret:
    file: ./wordpress-oidc-client-secret.txt
```

Security trade-offs:

- The plugin verifies the signature and the issuer of the ID token only with a JWKS address, so OpenID Connect stays off without one. Without `WORDPRESS_OIDC_ISSUER` the plugin expects the issuer to be the scheme, host and port of the login address; an identity provider whose issuer carries a path, such as Authentik or a Keycloak realm, needs `WORDPRESS_OIDC_ISSUER` or the discovery document.
- `WORDPRESS_OIDC_CREATE_USER=true` gives every person who may log in at the identity provider for this client a WordPress user with the default role, `subscriber` unless the site changed it. Restrict who may use the client with the policy of the application at the identity provider, or set `false`.
- `WORDPRESS_OIDC_LINK_BY_EMAIL=false` keeps every login on its own user. With `true`, a person whose address matches an existing user logs in as that user, an administrator included. The plugin links only when the identity provider reports the address as verified (`email_verified` true; false and absent are refused, `validate_existing_user_link()` of the plugin). Set `true` only where the identity provider proves the address of every account.
- `WORDPRESS_OIDC_PKCE=false` removes the proof that the code goes to the browser that asked for it; keep `true` unless the identity provider cannot handle PKCE.
- `WORDPRESS_OIDC_ALLOW_INTERNAL_IDP=true` lets WordPress send its server requests (token, userinfo, keys) to private addresses. Set it only when the identity provider is such a host and the configured addresses come from the operator. The request for the discovery document goes to `WORDPRESS_OIDC_ISSUER` whatever this setting says and follows no redirect.
- An issuer with an `http://` address sends the client secret and the tokens unencrypted; the container log names it once per discovery period. Use `https://` outside a closed test network.
- With `WORDPRESS_OIDC_LOGIN_TYPE=auto` nobody reaches the normal login form while the identity provider is down; keep `button` where the administrators must stay able to log in with a password.
- The client secret stays in the secret file. The settings page of the plugin prints it in its field, so the image masks it there, and saving that page stores no secret in the database. An administrator who may install plugins can still read the secret file through code of that plugin, as with the database password.

A site that has the plugin «OpenID Connect Generic Client» active in `wp-content/plugins` keeps its copy: the copy of the image stays unloaded and the container log says so, and the active copy reads the `WORDPRESS_OIDC_*` settings the same way. The plugin of the image lives in `/app`, outside the `wp-content` volume, so the stylesheet of its settings page is not served and the page appears unstyled.


## Persistence and Volumes

- WordPress lives in `/app`; all mutable data (uploads, plugins, themes) is under `/app/wp-content`. Mount one shared volume on `/app/wp-content` in both [mwaeckerlin/wordpress-php-fpm] and [mwaeckerlin/wordpress-nginx] so they see the same files.
- The generated secrets are stored under `/app/wp-secrets`. Mount that volume only into [mwaeckerlin/wordpress-php-fpm] so keys persist and nginx cannot read them.


## Internal Container Routing

WordPress makes internal requests to itself for REST API calls, WP-Cron jobs, and other operations. This image includes a filter in `wp-config.php` that automatically reroutes these self-referencing requests through the Docker container network instead of external ports.

### Rerouting

1. External requests can reach WordPress via `WORDPRESS_HOME` / `WORDPRESS_SITEURL` if set (e.g., `http://localhost:8321`).
2. Any self-call to `localhost` or `127.0.0.1` is always rerouted to the internal host (default `wordpress-nginx:8080`).
3. If `WORDPRESS_HOME` / `WORDPRESS_SITEURL` are set, self-calls to these URLs are rerouted to the same internal host.
4. REST URLs handed to the browser carry the external URL again, whichever internal host `NGINX_HOST` names.
5. This avoids port binding issues and keeps internal traffic on the Docker network.

### Variables

- `WORDPRESS_HOME`: External URL where WordPress is accessible from outside the container (optional)
- `WORDPRESS_SITEURL`: External URL for the WordPress site (optional)
- `NGINX_HOST`: Internal hostname:port for container-to-container requests (optional, default: `wordpress-nginx:8080`). Note: include the port number if you override it.

### Example

A Docker Compose setup with explicit URLs:

```yaml
wordpress-php-fpm:
  environment:
    WORDPRESS_HOME: http://localhost:8123
    WORDPRESS_SITEURL: http://localhost:8123
    NGINX_HOST: wordpress-nginx:8080  # optional override

wordpress-nginx:
  hostname: wordpress-nginx
  ports:
    - "${BIND_ADDRESS:+${BIND_ADDRESS:-}:}8123:8080"  # [host address:]external port:internal port
```

If you omit `WORDPRESS_HOME` / `WORDPRESS_SITEURL`, localhost/127.0.0.1 self-calls are still rerouted automatically to `wordpress-nginx:8080` by default.


[mwaeckerlin/php-fpm]: https://github.com/mwaeckerlin/php-fpm "PHP-FPM base image"
[mwaeckerlin/wordpress-php-fpm]: https://github.com/mwaeckerlin/wordpress-php-fpm "WordPress PHP-FPM backend"
[mwaeckerlin/wordpress-nginx]: https://github.com/mwaeckerlin/wordpress-nginx "WordPress NGINX frontend"
[mwaeckerlin/wordpress]: https://github.com/mwaeckerlin/wordpress "WordPress monorepo"
