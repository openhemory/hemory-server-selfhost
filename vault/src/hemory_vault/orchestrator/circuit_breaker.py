"""Circuit breaker and rate limiter for external cloud services."""

from __future__ import annotations

import logging
import time
from enum import Enum

logger = logging.getLogger(__name__)


class CircuitState(str, Enum):
    CLOSED = "closed"
    OPEN = "open"
    HALF_OPEN = "half_open"


class CircuitBreaker:
    """Per-provider circuit breaker with token-bucket rate limiting.

    - Token bucket: limits concurrent leased steps per provider.
    - Circuit breaker: CLOSED → OPEN (after N consecutive failures)
      → HALF_OPEN (after cooldown) → CLOSED (on success).
    """

    def __init__(
        self,
        provider: str,
        max_concurrent: int = 5,
        failure_threshold: int = 5,
        cooldown_s: float = 60.0,
    ):
        self.provider = provider
        self.max_concurrent = max_concurrent
        self.failure_threshold = failure_threshold
        self.cooldown_s = cooldown_s

        self._state = CircuitState.CLOSED
        self._active_count = 0
        self._consecutive_failures = 0
        self._last_failure_time: float = 0.0

    @property
    def state(self) -> CircuitState:
        if self._state == CircuitState.OPEN:
            if time.monotonic() - self._last_failure_time >= self.cooldown_s:
                self._state = CircuitState.HALF_OPEN
                logger.info("Circuit %s: OPEN → HALF_OPEN", self.provider)
        return self._state

    def can_acquire(self) -> bool:
        """Check if a new step can be leased for this provider."""
        state = self.state
        if state == CircuitState.OPEN:
            return False
        if state == CircuitState.HALF_OPEN:
            # Allow one probe request
            return self._active_count == 0
        # CLOSED: check token bucket
        return self._active_count < self.max_concurrent

    def acquire(self) -> bool:
        """Try to acquire a slot. Returns True if successful."""
        if not self.can_acquire():
            return False
        self._active_count += 1
        return True

    def release_unused(self) -> None:
        """Release a pre-acquired slot that was never actually used.

        Only decrements the active count without touching failure counters
        or circuit state, so it won't mask failures or close a half-open breaker.
        """
        self._active_count = max(0, self._active_count - 1)

    def release_success(self) -> None:
        """Release a slot after successful completion."""
        self._active_count = max(0, self._active_count - 1)
        if self._state == CircuitState.HALF_OPEN:
            self._state = CircuitState.CLOSED
            self._consecutive_failures = 0
            logger.info("Circuit %s: HALF_OPEN → CLOSED", self.provider)
        else:
            self._consecutive_failures = 0

    def release_failure(self) -> None:
        """Release a slot after failure."""
        self._active_count = max(0, self._active_count - 1)
        self._consecutive_failures += 1
        self._last_failure_time = time.monotonic()

        if self._state == CircuitState.HALF_OPEN:
            self._state = CircuitState.OPEN
            logger.warning("Circuit %s: HALF_OPEN → OPEN", self.provider)
        elif self._consecutive_failures >= self.failure_threshold:
            self._state = CircuitState.OPEN
            logger.warning(
                "Circuit %s: CLOSED → OPEN (failures=%d)",
                self.provider, self._consecutive_failures,
            )

    @property
    def active_count(self) -> int:
        return self._active_count

    @property
    def consecutive_failures(self) -> int:
        return self._consecutive_failures


class CircuitBreakerRegistry:
    """Registry of per-provider circuit breakers."""

    def __init__(self):
        self._breakers: dict[str, CircuitBreaker] = {}

    def register(
        self,
        provider: str,
        max_concurrent: int = 5,
        failure_threshold: int = 5,
        cooldown_s: float = 60.0,
    ) -> CircuitBreaker:
        cb = CircuitBreaker(provider, max_concurrent, failure_threshold, cooldown_s)
        self._breakers[provider] = cb
        return cb

    def get(self, provider: str) -> CircuitBreaker | None:
        return self._breakers.get(provider)

    def can_acquire(self, provider: str) -> bool:
        cb = self._breakers.get(provider)
        if cb is None:
            return True  # No breaker registered → no limit
        return cb.can_acquire()

    def acquire(self, provider: str) -> bool:
        cb = self._breakers.get(provider)
        if cb is None:
            return True
        return cb.acquire()

    def release_unused(self, provider: str) -> None:
        cb = self._breakers.get(provider)
        if cb:
            cb.release_unused()

    def release_success(self, provider: str) -> None:
        cb = self._breakers.get(provider)
        if cb:
            cb.release_success()

    def release_failure(self, provider: str) -> None:
        cb = self._breakers.get(provider)
        if cb:
            cb.release_failure()
