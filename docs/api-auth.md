# Authentication API Documentation

## Overview

Hemory uses JWT-based authentication with Apple Sign In. The authentication system provides:

- **Apple ID Login**: Sign in with Apple identity tokens
- **JWT Access Tokens**: Short-lived (15 minutes) tokens for API access
- **Refresh Tokens**: Long-lived (30 days) opaque tokens for token renewal
- **Token Rotation**: Automatic refresh token rotation for security
- **Session Management**: Server-side session tracking

## Base URL

```
Production: https://api.hemory.app
Development: http://localhost:8033
```

## Authentication Flow

```
1. iOS App → Apple Sign In → Identity Token
2. POST /api/v1/auth/apple-login → Access Token + Refresh Token
3. API Requests with Authorization: Bearer <access_token>
4. Token expires → POST /api/v1/auth/refresh → New tokens
5. DELETE /api/v1/auth/logout → Session cleanup
```

---

## Endpoints

### 1. Apple Login (New)

**Endpoint**: `POST /api/v1/auth/apple-login-new`

**Description**: Authenticate with Apple identity token and receive JWT access + refresh tokens.

**Request Body**:
```json
{
  "identity_token": "eyJhbGciOiJSUzI1NiI...",
  "display_name": "John Doe",  // Optional, provided by Apple on first login
  "email": "user@privaterelay.appleid.com"  // Optional
}
```

**Response** (200 OK):
```json
{
  "access_token": "eyJhbGciOiJSUzI1NiI...",
  "refresh_token": "hrt_a1b2c3d4e5f6...",
  "token_type": "Bearer",
  "expires_in": 900,
  "user_id": "a1b2c3d4e5f6g7h8"
}
```

**Error Responses**:
- `401 Unauthorized`: Invalid or expired identity token
- `403 Forbidden`: User not in whitelist (if whitelist enabled)
- `500 Internal Server Error`: Server error

**Example**:
```bash
curl -X POST https://api.hemory.app/api/v1/auth/apple-login-new \
  -H "Content-Type: application/json" \
  -d '{
    "identity_token": "eyJhbGciOiJSUzI1NiI...",
    "display_name": "John Doe",
    "email": "john@privaterelay.appleid.com"
  }'
```

---

### 2. Refresh Token

**Endpoint**: `POST /api/v1/auth/refresh`

**Description**: Exchange a refresh token for new access + refresh tokens. Implements token rotation.

**Request Body**:
```json
{
  "refresh_token": "hrt_a1b2c3d4e5f6..."
}
```

**Response** (200 OK):
```json
{
  "access_token": "eyJhbGciOiJSUzI1NiI...",
  "refresh_token": "hrt_new_token...",
  "token_type": "Bearer",
  "expires_in": 900,
  "user_id": "a1b2c3d4e5f6g7h8"
}
```

**Error Responses**:
- `401 Unauthorized`: Invalid, expired, or reused refresh token
- `500 Internal Server Error`: Server error

**Security Notes**:
- Old refresh token is immediately invalidated
- Reusing an old token triggers security event (all user tokens revoked)

**Example**:
```bash
curl -X POST https://api.hemory.app/api/v1/auth/refresh \
  -H "Content-Type: application/json" \
  -d '{
    "refresh_token": "hrt_a1b2c3d4e5f6..."
  }'
```

---

### 3. Logout

**Endpoint**: `DELETE /api/v1/auth/logout`

**Description**: Invalidate current session and refresh tokens.

**Headers**:
```
Authorization: Bearer <access_token>
```

**Response**: `204 No Content`

**Error Responses**:
- `401 Unauthorized`: Invalid or expired access token

**Example**:
```bash
curl -X DELETE https://api.hemory.app/api/v1/auth/logout \
  -H "Authorization: Bearer eyJhbGciOiJSUzI1NiI..."
```

---

### 4. Get Session Info

**Endpoint**: `GET /api/v1/auth/session`

**Description**: Retrieve current authentication session information.

**Headers**:
```
Authorization: Bearer <access_token>
```

**Response** (200 OK):
```json
{
  "user_id": "a1b2c3d4e5f6g7h8",
  "created_at": 1700000000,
  "last_active_at": 1700000900
}
```

**Error Responses**:
- `401 Unauthorized`: Invalid or expired access token
- `404 Not Found`: No active session

**Example**:
```bash
curl -X GET https://api.hemory.app/api/v1/auth/session \
  -H "Authorization: Bearer eyJhbGciOiJSUzI1NiI..."
```

---

### 5. JWKS (Public Keys)

**Endpoint**: `GET /api/v1/auth/.well-known/jwks.json`

**Description**: Retrieve RSA public keys for JWT verification (used by vault/worker services).

**Authentication**: None (public endpoint)

**Response** (200 OK):
```json
{
  "keys": [
    {
      "kty": "RSA",
      "kid": "hemory-2024-01",
      "use": "sig",
      "alg": "RS256",
      "n": "...",
      "e": "AQAB"
    }
  ]
}
```

**Example**:
```bash
curl https://api.hemory.app/api/v1/auth/.well-known/jwks.json
```

---

## Deprecated Endpoints

### ⚠️ Apple Login (Old)

**Endpoint**: `POST /api/v1/auth/apple-login`

**Status**: **DEPRECATED** - Use `/api/v1/auth/apple-login-new` instead

**Deprecation Date**: 2026-02-07

**Removal Date**: TBD (after all clients migrate)

**Migration Guide**:
- Old endpoint uses HMAC tokens stored in Redis
- New endpoint uses JWT with RS256 signatures
- Update client to use `identity_token` instead of `appleUserId`
- Store both `access_token` and `refresh_token` from response
- Implement token refresh logic

---

## Authentication Headers

All authenticated endpoints require:

```
Authorization: Bearer <access_token>
```

**Example**:
```bash
curl https://api.hemory.app/api/v1/sessions \
  -H "Authorization: Bearer eyJhbGciOiJSUzI1NiI..."
```

---

## Token Lifecycle

### Access Token
- **Type**: JWT (RS256)
- **Lifetime**: 15 minutes
- **Storage**: Client memory (not persistent)
- **Verification**: Local (using public key)
- **Revocation**: Not supported (short lifetime)

### Refresh Token
- **Type**: Opaque (random string)
- **Lifetime**: 30 days
- **Storage**: Secure storage (iOS Keychain)
- **Verification**: Server-side (Redis lookup)
- **Revocation**: Supported (immediate)

### Token Refresh Strategy

**Proactive Refresh** (Recommended):
```
if (token_expires_in < 60 seconds) {
  refresh_token()
}
```

**Reactive Refresh**:
```
on 401 response:
  refresh_token()
  retry_original_request()
```

---

## Error Codes

| Code | Error | Description |
|------|-------|-------------|
| `MISSING_TOKEN` | 401 | Authorization header missing |
| `INVALID_AUTH_HEADER` | 401 | Authorization header format invalid |
| `TOKEN_EXPIRED` | 401 | Access token has expired |
| `INVALID_TOKEN` | 401 | Token signature or claims invalid |
| `INVALID_AUDIENCE` | 401 | Token audience mismatch |
| `INVALID_IDENTITY_TOKEN` | 401 | Apple identity token invalid |
| `INVALID_REFRESH_TOKEN` | 401 | Refresh token not found or expired |
| `TOKEN_REUSE_DETECTED` | 401 | Security violation: token reused |
| `NOT_IN_WHITELIST` | 403 | User not authorized (whitelist) |
| `SESSION_NOT_FOUND` | 404 | Auth session expired or not found |
| `AUTH_CONFIG_ERROR` | 500 | Server authentication misconfigured |
| `LOGIN_FAILED` | 500 | Login process failed |
| `REFRESH_FAILED` | 500 | Token refresh failed |

---

## Security Best Practices

### Client-Side

1. **Store tokens securely**: Use iOS Keychain for refresh tokens
2. **Never log tokens**: Avoid logging access/refresh tokens
3. **Implement token refresh**: Refresh before expiration
4. **Handle 401 gracefully**: Refresh and retry, or redirect to login
5. **Clear tokens on logout**: Remove from secure storage

### Server-Side

1. **Validate all tokens**: Verify signature, expiration, audience, issuer
2. **Use short-lived access tokens**: 15 minutes maximum
3. **Implement token rotation**: Invalidate old refresh tokens
4. **Detect token reuse**: Revoke all tokens on suspicious activity
5. **Rate limit auth endpoints**: Prevent brute force attacks

---

## JWT Claims

### Access Token Claims

```json
{
  "sub": "a1b2c3d4e5f6g7h8",      // User ID (internal)
  "iss": "hemory-router",          // Issuer
  "aud": "hemory",                 // Audience
  "iat": 1700000000,               // Issued at (Unix timestamp)
  "exp": 1700000900,               // Expires at (Unix timestamp)
  "jti": "unique-token-id"         // JWT ID (unique)
}
```

### Verification Requirements

- **Algorithm**: RS256 (RSA + SHA-256)
- **Issuer**: Must be `hemory-router`
- **Audience**: Must be `hemory`
- **Expiration**: Must not be expired
- **Signature**: Must be valid (verify with public key from JWKS)

---

## Testing

### Development Mode

Set `APPLE_PASS_THROUGH=true` to skip Apple identity token signature verification (for local testing only).

**⚠️ WARNING**: Never enable in production!

### Test Tokens

Use the JWKS endpoint to get public keys for testing JWT verification:

```bash
# Get public key
curl http://localhost:8033/api/v1/auth/.well-known/jwks.json

# Verify token at jwt.io using the public key
```

---

## Support

For issues or questions:
- GitHub Issues: [hemorydesign/issues](https://github.com/hemorydesign/issues)
- Email: support@hemory.app
