#ifndef LADYBIRD_WEBAPPS_H
#define LADYBIRD_WEBAPPS_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/** Opaque handle representing a loaded Ladybird web app config, identity, and URL guard. */
typedef struct LbWebAppHandle LbWebAppHandle;

/** Runtime sharing modes returned by lb_webapp_runtime_mode(). */
enum {
    LB_WEBAPP_RUNTIME_ERROR = -1,
    LB_WEBAPP_RUNTIME_SHARED_ENGINE_DAEMON = 0,
    LB_WEBAPP_RUNTIME_SHARED_HOST_PROCESS = 1,
    LB_WEBAPP_RUNTIME_DEDICATED_PROCESS = 2
};

/** Create a handle from an app.toml path. Returns NULL on error or NULL path. */
LbWebAppHandle* lb_webapp_from_file(const char* config_path);

/** Free a handle returned by lb_webapp_from_file(). Safe to call with NULL. */
void lb_webapp_free(LbWebAppHandle* handle);

/** Borrow the app's UTF-8 display name (valid until lb_webapp_free). */
const char* lb_webapp_name_ptr(const LbWebAppHandle* handle);

/** Borrow the app's reverse-DNS isolation identity (valid until lb_webapp_free). */
const char* lb_webapp_app_identity_ptr(const LbWebAppHandle* handle);

/** Return LB_WEBAPP_RUNTIME_* mode code, or -1 if handle is NULL. */
int32_t lb_webapp_runtime_mode(const LbWebAppHandle* handle);

/** Return 1 if url is allowed by the app's UrlGuard, 0 otherwise. */
int32_t lb_webapp_is_url_allowed(const LbWebAppHandle* handle, const char* url);

#ifdef __cplusplus
}
#endif

#endif /* LADYBIRD_WEBAPPS_H */
