"""Task fetcher - polls Vault for pending tasks and claims them."""

from __future__ import annotations

import asyncio
import logging
from typing import Optional

import httpx

from hemory_worker.config import WorkerConfig
from hemory_worker.task_fetch.models import (
    AudioSegment,
    ClaimTaskRequest,
    ClaimTaskResponse,
    ListTasksResponse,
    Task,
    TaskStatus,
)

logger = logging.getLogger(__name__)


class TaskFetcher:
    """Fetches tasks from Vault and claims them for processing."""

    def __init__(self, config: WorkerConfig):
        """Initialize task fetcher.

        Args:
            config: Worker configuration
        """
        self.config = config
        self.vault_url = config.vault_url.rstrip("/")
        self.worker_id = config.worker_id
        self.poll_interval = config.poll_interval
        self.running = False
        self._task: Optional[asyncio.Task] = None
        self.task_queue = None  # Injected by api.py

        # HTTP client with timeout
        self.client = httpx.AsyncClient(
            timeout=httpx.Timeout(30.0),
            headers=self._build_headers(),
            trust_env=False,
        )

    def _build_headers(self) -> dict[str, str]:
        """Build HTTP headers for Vault requests."""
        headers = {"Content-Type": "application/json"}
        if self.config.vault_secret:
            headers["X-Ingest-Secret"] = self.config.vault_secret
        return headers

    async def start(self) -> None:
        """Start the task fetcher background loop."""
        if self.running:
            logger.warning("Task fetcher already running")
            return

        self.running = True
        self._task = asyncio.create_task(self._poll_loop())
        logger.info(f"Task fetcher started (poll_interval={self.poll_interval}s)")

    async def stop(self) -> None:
        """Stop the task fetcher background loop."""
        if not self.running:
            return

        self.running = False
        if self._task:
            self._task.cancel()
            try:
                await self._task
            except asyncio.CancelledError:
                pass
        await self.client.aclose()
        logger.info("Task fetcher stopped")

    async def _poll_loop(self) -> None:
        """Main polling loop - fetches and claims tasks."""
        while self.running:
            try:
                await self._fetch_and_claim_tasks()
            except asyncio.CancelledError:
                break
            except Exception as e:
                logger.error(f"Error in poll loop: {e}", exc_info=True)

            # Wait for next poll interval
            try:
                await asyncio.sleep(self.poll_interval)
            except asyncio.CancelledError:
                break

    async def _release_with_retry(self, task_id: str) -> None:
        """Release a claimed task back to pending with retries.

        Retries up to 3 times with exponential backoff to avoid
        leaving tasks stuck in processing state.
        """
        for attempt in range(3):
            success = await self.release_task(task_id)
            if success:
                return
            await asyncio.sleep(2 ** attempt)  # 1s, 2s, 4s
        logger.error(f"Failed to release task {task_id} after 3 attempts, task may be stuck in processing")

    async def _fetch_and_claim_tasks(self) -> None:
        """Fetch pending tasks from Vault and attempt to claim one."""
        try:
            # Check if queue is full
            if self.task_queue and self.task_queue.is_full:
                logger.debug("Task queue is full, skipping fetch")
                return

            # Fetch pending tasks
            tasks = await self.list_tasks(status="pending", limit=10)
            if not tasks:
                logger.debug("No pending tasks found")
                return

            logger.info(f"Found {len(tasks)} pending task(s)")

            # Try to claim the first task
            for task in tasks:
                claimed_task = await self.claim_task(task.task_id)
                if claimed_task:
                    logger.info(f"Successfully claimed task: {task.task_id}")
                    
                    # Enqueue task for processing
                    if self.task_queue:
                        success = self.task_queue.enqueue(claimed_task)
                        if success:
                            logger.info(f"Task enqueued: {task.task_id}")
                        else:
                            # Enqueue failed — release claim back to pending
                            logger.warning(f"Failed to enqueue task {task.task_id} (queue full), releasing claim")
                            await self._release_with_retry(task.task_id)
                    else:
                        logger.error(f"No task queue configured, releasing claim for {task.task_id}")
                        await self._release_with_retry(task.task_id)
                    
                    break
                else:
                    logger.debug(f"Failed to claim task: {task.task_id} (already claimed)")

        except httpx.HTTPStatusError as e:
            if e.response.status_code == 401:
                logger.critical(
                    f"Authentication failed (401): Invalid vault_secret. Stopping fetcher."
                )
                self.running = False
            elif e.response.status_code >= 500:
                logger.warning(f"Vault server error ({e.response.status_code}): {e}")
            else:
                logger.error(f"HTTP error fetching tasks: {e}")
        except httpx.RequestError as e:
            logger.warning(f"Network error connecting to Vault: {e}")
        except Exception as e:
            logger.error(f"Unexpected error fetching tasks: {e}", exc_info=True)

    async def list_tasks(
        self, status: str = "pending", limit: int = 10
    ) -> list[Task]:
        """List tasks from Vault.

        Args:
            status: Task status filter (pending, processing, completed, failed)
            limit: Maximum number of tasks to return

        Returns:
            List of tasks

        Raises:
            httpx.HTTPStatusError: On HTTP error responses
            httpx.RequestError: On network errors
        """
        url = f"{self.vault_url}/ingest/tasks"
        params = {"status": status, "limit": limit, "worker_id": self.worker_id}

        logger.debug(f"Fetching tasks: {url} (status={status}, limit={limit})")
        response = await self.client.get(url, params=params)
        response.raise_for_status()

        data = response.json()
        list_response = ListTasksResponse(**data)
        return list_response.tasks

    async def release_my_processing_tasks(self) -> int:
        """Release all processing tasks owned by this worker back to pending.

        Called on startup to clean up tasks from a previous unclean shutdown.
        Returns the number of tasks released.
        """
        released = 0
        try:
            tasks = await self.list_tasks(status="processing", limit=100)
            for task in tasks:
                if task.processing and task.processing.worker_id == self.worker_id:
                    success = await self.release_task(task.task_id)
                    if success:
                        released += 1
                        logger.info(f"Startup: released stale task {task.task_id}")
        except Exception as e:
            logger.warning(f"Startup release_my_processing_tasks failed: {e}")
        return released

    async def claim_task(self, task_id: str) -> Optional[Task]:
        """Claim a task from Vault.

        Args:
            task_id: Task identifier (user_id/base_name)

        Returns:
            Claimed task with full details, or None if already claimed

        Raises:
            httpx.HTTPStatusError: On HTTP error responses (except 409)
            httpx.RequestError: On network errors
        """
        url = f"{self.vault_url}/ingest/tasks/{task_id}/claim"
        request = ClaimTaskRequest(worker_id=self.worker_id)

        logger.debug(f"Claiming task: {task_id}")
        try:
            response = await self.client.post(url, json=request.model_dump())
            response.raise_for_status()

            data = response.json()
            claim_response = ClaimTaskResponse(**data)

            # Build full Task object with claimed details
            segments = [
                AudioSegment(**seg) if isinstance(seg, dict) else seg
                for seg in claim_response.segments
            ]
            task = Task(
                task_id=claim_response.task_id,
                user_id=claim_response.user_id,
                base_name=claim_response.base_name,
                processing=claim_response.processing,
                audio_dir=claim_response.audio_dir,
                segments=segments,
            )
            return task

        except httpx.HTTPStatusError as e:
            if e.response.status_code == 409:
                # Task already claimed by another worker
                logger.debug(f"Task {task_id} already claimed (409 Conflict)")
                return None
            raise

    async def heartbeat_task(self, task_id: str) -> bool:
        """Update task heartbeat.

        Args:
            task_id: Task identifier

        Returns:
            True if heartbeat succeeded, False otherwise
        """
        url = f"{self.vault_url}/ingest/tasks/{task_id}/heartbeat"
        request = {"worker_id": self.worker_id}

        try:
            response = await self.client.post(url, json=request)
            response.raise_for_status()
            logger.debug(f"Heartbeat updated for task: {task_id}")
            return True
        except httpx.HTTPStatusError as e:
            if e.response.status_code == 403:
                logger.error(f"Worker ID mismatch for task {task_id} (403)")
            elif e.response.status_code == 404:
                logger.warning(f"Task {task_id} not found (404)")
            else:
                logger.error(f"Heartbeat failed for task {task_id}: {e}")
            return False
        except httpx.RequestError as e:
            logger.warning(f"Network error updating heartbeat for {task_id}: {e}")
            return False

    async def complete_task(self, task_id: str) -> bool:
        """Mark task as completed.

        Args:
            task_id: Task identifier

        Returns:
            True if completion succeeded, False otherwise
        """
        url = f"{self.vault_url}/ingest/tasks/{task_id}/complete"
        request = {"worker_id": self.worker_id}

        try:
            response = await self.client.post(url, json=request)
            response.raise_for_status()
            logger.info(f"Task marked as completed: {task_id}")
            return True
        except httpx.HTTPStatusError as e:
            logger.error(f"Failed to complete task {task_id}: {e}")
            return False
        except httpx.RequestError as e:
            logger.warning(f"Network error completing task {task_id}: {e}")
            return False

    async def fail_task(self, task_id: str, error: str) -> bool:
        """Mark task as failed.

        Args:
            task_id: Task identifier
            error: Error message

        Returns:
            True if failure marking succeeded, False otherwise
        """
        url = f"{self.vault_url}/ingest/tasks/{task_id}/fail"
        request = {"worker_id": self.worker_id, "error": error}

        try:
            response = await self.client.post(url, json=request)
            response.raise_for_status()
            logger.info(f"Task marked as failed: {task_id} (error: {error})")
            return True
        except httpx.HTTPStatusError as e:
            logger.error(f"Failed to mark task {task_id} as failed: {e}")
            return False
        except httpx.RequestError as e:
            logger.warning(f"Network error failing task {task_id}: {e}")
            return False

    async def retry_task(self, task_id: str) -> dict:
        """Request Vault to retry a failed task.

        Args:
            task_id: Task identifier

        Returns:
            Dict with status info from Vault

        Raises:
            httpx.HTTPStatusError: On HTTP error responses
            httpx.RequestError: On network errors
        """
        url = f"{self.vault_url}/ingest/tasks/{task_id}/retry"
        request = {"worker_id": self.worker_id}

        response = await self.client.post(url, json=request)
        response.raise_for_status()
        return response.json()

    async def release_task(self, task_id: str) -> bool:
        """Release a claimed task back to pending state.

        Used when a worker claims a task but cannot process it
        (e.g. queue full). Transitions processing → pending.

        Args:
            task_id: Task identifier

        Returns:
            True if release succeeded, False otherwise
        """
        url = f"{self.vault_url}/ingest/tasks/{task_id}/release"
        request = {"worker_id": self.worker_id}

        try:
            response = await self.client.post(url, json=request)
            response.raise_for_status()
            logger.info(f"Task released back to pending: {task_id}")
            return True
        except httpx.HTTPStatusError as e:
            logger.error(f"Failed to release task {task_id}: {e}")
            return False
        except httpx.RequestError as e:
            logger.warning(f"Network error releasing task {task_id}: {e}")
            return False
