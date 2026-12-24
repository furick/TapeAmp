#include "CAudioBridge.h"
#include <libssh/libssh.h>
#include <libssh/sftp.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>

struct PDSFTPSession {
    ssh_session ssh;
    sftp_session sftp;
};

struct PDSFTPFile {
    sftp_file handle;
};

static void sftp_set_err(char *buf, size_t len, const char *msg, ssh_session ssh) {
    if (!buf || len == 0) return;
    if (ssh) {
        snprintf(buf, len, "%s: %s", msg, ssh_get_error(ssh));
    } else {
        snprintf(buf, len, "%s", msg);
    }
}

PDSFTPSession *pd_sftp_connect(const char *host,
                               int port,
                               const char *username,
                               const char *password,
                               const char *private_key_path,
                               char *err_buf,
                               size_t err_buf_len) {
    ssh_session ssh = ssh_new();
    if (!ssh) {
        sftp_set_err(err_buf, err_buf_len, "Failed to allocate ssh_session", NULL);
        return NULL;
    }

    long timeout = 5;
    ssh_options_set(ssh, SSH_OPTIONS_HOST, host);
    ssh_options_set(ssh, SSH_OPTIONS_PORT, &port);
    ssh_options_set(ssh, SSH_OPTIONS_USER, username);
    ssh_options_set(ssh, SSH_OPTIONS_TIMEOUT, &timeout);

    if (ssh_connect(ssh) != SSH_OK) {
        sftp_set_err(err_buf, err_buf_len, "SSH connect failed", ssh);
        ssh_free(ssh);
        return NULL;
    }

    int auth = SSH_AUTH_DENIED;
    if (private_key_path && private_key_path[0] != '\0') {
        ssh_key priv = NULL;
        if (ssh_pki_import_privkey_file(private_key_path, password, NULL, NULL, &priv) == SSH_OK) {
            auth = ssh_userauth_publickey(ssh, NULL, priv);
            ssh_key_free(priv);
        }
    }
    if (auth != SSH_AUTH_SUCCESS && password && password[0] != '\0') {
        auth = ssh_userauth_password(ssh, NULL, password);
    }
    if (auth != SSH_AUTH_SUCCESS && password && password[0] != '\0') {
        // Fallback for Debian/Linux OpenSSH servers using PAM keyboard-interactive
        int krc = ssh_userauth_kbdint(ssh, NULL, NULL);
        while (krc == SSH_AUTH_INFO) {
            int nprompts = ssh_userauth_kbdint_getnprompts(ssh);
            for (int ip = 0; ip < nprompts; ip++) {
                ssh_userauth_kbdint_setanswer(ssh, (unsigned int)ip, password);
            }
            krc = ssh_userauth_kbdint(ssh, NULL, NULL);
        }
        if (krc == SSH_AUTH_SUCCESS) {
            auth = SSH_AUTH_SUCCESS;
        }
    }
    if (auth != SSH_AUTH_SUCCESS) {
        auth = ssh_userauth_publickey_auto(ssh, NULL, password);
    }
    if (auth != SSH_AUTH_SUCCESS) {
        sftp_set_err(err_buf, err_buf_len, "SSH authentication failed", ssh);
        ssh_disconnect(ssh);
        ssh_free(ssh);
        return NULL;
    }

    sftp_session sftp = sftp_new(ssh);
    if (!sftp || sftp_init(sftp) != SSH_OK) {
        sftp_set_err(err_buf, err_buf_len, "SFTP init failed", ssh);
        if (sftp) sftp_free(sftp);
        ssh_disconnect(ssh);
        ssh_free(ssh);
        return NULL;
    }

    PDSFTPSession *sess = (PDSFTPSession *)calloc(1, sizeof(PDSFTPSession));
    if (!sess) {
        sftp_free(sftp);
        ssh_disconnect(ssh);
        ssh_free(ssh);
        return NULL;
    }
    sess->ssh = ssh;
    sess->sftp = sftp;
    return sess;
}

void pd_sftp_disconnect(PDSFTPSession *session) {
    if (!session) return;
    if (session->sftp) sftp_free(session->sftp);
    if (session->ssh) {
        ssh_disconnect(session->ssh);
        ssh_free(session->ssh);
    }
    free(session);
}

int pd_sftp_list_dir(PDSFTPSession *session,
                     const char *remote_path,
                     PDSFTPEntry *out_entries,
                     int max_entries) {
    sftp_dir dir = sftp_opendir(session->sftp, remote_path);
    if (!dir) return -1;

    int count = 0;
    sftp_attributes attrs = NULL;
    while (count < max_entries && (attrs = sftp_readdir(session->sftp, dir)) != NULL) {
        if (attrs->name && strcmp(attrs->name, ".") != 0 && strcmp(attrs->name, "..") != 0) {
            memset(&out_entries[count], 0, sizeof(PDSFTPEntry));
            snprintf(out_entries[count].name, sizeof(out_entries[count].name), "%s", attrs->name);
            out_entries[count].size = attrs->size;
            out_entries[count].is_directory = (attrs->type == SSH_FILEXFER_TYPE_DIRECTORY);
            out_entries[count].mtime = attrs->mtime64;
            count++;
        }
        sftp_attributes_free(attrs);
    }
    sftp_closedir(dir);
    return count;
}

int pd_sftp_stat(PDSFTPSession *session,
                 const char *remote_path,
                 uint64_t *out_size,
                 bool *out_is_dir) {
    sftp_attributes attrs = sftp_stat(session->sftp, remote_path);
    if (!attrs) return -1;
    *out_size = attrs->size;
    *out_is_dir = (attrs->type == SSH_FILEXFER_TYPE_DIRECTORY);
    sftp_attributes_free(attrs);
    return 0;
}

PDSFTPFile *pd_sftp_open_file(PDSFTPSession *session, const char *remote_path) {
    sftp_file f = sftp_open(session->sftp, remote_path, O_RDONLY, 0);
    if (!f) return NULL;
    PDSFTPFile *wrapper = (PDSFTPFile *)calloc(1, sizeof(PDSFTPFile));
    if (!wrapper) {
        sftp_close(f);
        return NULL;
    }
    wrapper->handle = f;
    return wrapper;
}

int64_t pd_sftp_read_at(PDSFTPFile *file, uint64_t offset, uint8_t *out_buf, size_t len) {
    if (!file || !file->handle || !out_buf) return -1;
    if (len == 0) return 0;
    if (sftp_seek64(file->handle, offset) != 0) return -1;
    // SFTP packets are commonly capped at 32-64KB per sftp_read(); loop until full len or true EOF!
    size_t total = 0;
    while (total < len) {
        size_t chunk = len - total;
        if (chunk > 65536) chunk = 65536;
        ssize_t n = sftp_read(file->handle, out_buf + total, chunk);
        if (n < 0) {
            return total > 0 ? (int64_t)total : -1;
        }
        if (n == 0) {
            break; // True EOF
        }
        total += (size_t)n;
    }
    return (int64_t)total;
}

void pd_sftp_close_file(PDSFTPFile *file) {
    if (!file) return;
    if (file->handle) sftp_close(file->handle);
    free(file);
}
