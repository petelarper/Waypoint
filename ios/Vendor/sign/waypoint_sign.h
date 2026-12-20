// Signs Waypoint Go with the user's Apple ID on the iPhone. See src/lib.rs.
// Each function returns NULL on success, or an error message to free with ws_string_free.
#ifndef WAYPOINT_SIGN_H
#define WAYPOINT_SIGN_H

typedef char *_Nullable (*ws_code_callback)(void *_Nullable context);

char *_Nullable ws_login(const char *_Nonnull data_dir, const char *_Nonnull email,
                         const char *_Nonnull password, ws_code_callback _Nullable code,
                         void *_Nullable context);
char *_Nullable ws_account(const char *_Nonnull data_dir);
char *_Nullable ws_logout(const char *_Nonnull data_dir);
char *_Nullable ws_sign(const char *_Nonnull data_dir, const char *_Nonnull ipa,
                        const char *_Nonnull output, const char *_Nonnull udid,
                        const char *_Nonnull device_name);
void ws_string_free(char *_Nullable text);

#endif
