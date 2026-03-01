"""Tests for orchestrator circuit breaker and registry."""

import time
from unittest.mock import patch

import pytest

from hemory_vault.orchestrator.circuit_breaker import (
    CircuitBreaker,
    CircuitBreakerRegistry,
    CircuitState,
)


class TestCircuitBreaker:
    def test_initial_state_closed(self):
        cb = CircuitBreaker("test", max_concurrent=3, failure_threshold=3)
        assert cb.state == CircuitState.CLOSED

    def test_acquire_within_limit(self):
        cb = CircuitBreaker("test", max_concurrent=2)
        assert cb.acquire()
        assert cb.acquire()
        assert cb.active_count == 2

    def test_acquire_exceeds_limit(self):
        cb = CircuitBreaker("test", max_concurrent=1)
        assert cb.acquire()
        assert not cb.acquire()

    def test_release_success_resets_failures(self):
        cb = CircuitBreaker("test", max_concurrent=5, failure_threshold=5)
        cb.acquire()
        cb.release_failure()
        assert cb.consecutive_failures == 1
        cb.acquire()
        cb.release_success()
        assert cb.consecutive_failures == 0

    def test_consecutive_failures_opens_circuit(self):
        cb = CircuitBreaker("test", max_concurrent=10, failure_threshold=3)
        for _ in range(3):
            cb.acquire()
            cb.release_failure()
        assert cb.state == CircuitState.OPEN

    def test_open_blocks_acquire(self):
        cb = CircuitBreaker("test", max_concurrent=10, failure_threshold=2)
        for _ in range(2):
            cb.acquire()
            cb.release_failure()
        assert cb.state == CircuitState.OPEN
        assert not cb.acquire()

    def test_cooldown_transitions_to_half_open(self):
        cb = CircuitBreaker("test", max_concurrent=10, failure_threshold=1, cooldown_s=0.5)
        cb.acquire()
        cb.release_failure()
        assert cb._state == CircuitState.OPEN
        time.sleep(0.6)
        assert cb.state == CircuitState.HALF_OPEN

    def test_half_open_allows_one_probe(self):
        cb = CircuitBreaker("test", max_concurrent=10, failure_threshold=1, cooldown_s=0.0)
        cb.acquire()
        cb.release_failure()
        # cooldown_s=0 → immediately half-open
        assert cb.state == CircuitState.HALF_OPEN
        assert cb.acquire()
        # Second acquire blocked in half-open (active_count > 0)
        assert not cb.acquire()

    def test_half_open_success_closes(self):
        cb = CircuitBreaker("test", max_concurrent=10, failure_threshold=1, cooldown_s=0.0)
        cb.acquire()
        cb.release_failure()
        assert cb.state == CircuitState.HALF_OPEN
        cb.acquire()
        cb.release_success()
        assert cb.state == CircuitState.CLOSED

    def test_half_open_failure_reopens(self):
        cb = CircuitBreaker("test", max_concurrent=10, failure_threshold=1, cooldown_s=0.0)
        cb.acquire()
        cb.release_failure()
        assert cb.state == CircuitState.HALF_OPEN
        cb.acquire()
        cb.release_failure()
        assert cb._state == CircuitState.OPEN


class TestCircuitBreakerRegistry:
    def test_register_and_get(self):
        reg = CircuitBreakerRegistry()
        cb = reg.register("openai", max_concurrent=3)
        assert reg.get("openai") is cb
        assert reg.get("unknown") is None

    def test_unregistered_provider_allows_all(self):
        reg = CircuitBreakerRegistry()
        assert reg.can_acquire("unregistered")
        assert reg.acquire("unregistered")

    def test_acquire_release_through_registry(self):
        reg = CircuitBreakerRegistry()
        reg.register("svc", max_concurrent=1, failure_threshold=2)
        assert reg.acquire("svc")
        assert not reg.acquire("svc")
        reg.release_success("svc")
        assert reg.acquire("svc")
        reg.release_failure("svc")
        reg.acquire("svc")
        reg.release_failure("svc")
        cb = reg.get("svc")
        assert cb.state == CircuitState.OPEN
