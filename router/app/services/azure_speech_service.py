"""
Azure Speech Service - Azure Speech to Text Batch Transcription
"""
import json
import requests
from typing import Optional

from app.config import get_config
from app.utils.logger import setup_logger

logger = setup_logger("services.azure_speech")


class AzureSpeechService:
    def __init__(self):
        config = get_config()
        self.subscription_key = config.azure.speech.key
        self.region = config.azure.speech.region
        logger.debug(f"AzureSpeechService initialized (region: {self.region})")

    async def start_transcription_from_blob(
        self,
        user_id: str,
        conversation_hash: str,
        segment_type: str,
        blob_url: str,
        output_container: str,
        output_blob_path: str
    ) -> str:
        """
        Start Azure Speech Batch Transcription from Blob URL
        Returns: transcription_job_id (URL)
        """
        display_name = f"hemory_{user_id[:8]}_{conversation_hash[:8]}_{segment_type}"

        logger.info(f"Starting Azure Speech transcription: {display_name}")
        logger.info(f"Blob URL: {blob_url[:80]}...")

        endpoint = f"https://{self.region}.api.cognitive.microsoft.com/speechtotext/v3.1/transcriptions"

        headers = {
            "Ocp-Apim-Subscription-Key": self.subscription_key,
            "Content-Type": "application/json"
        }

        data = {
            "contentUrls": [blob_url],
            "locale": "zh-CN",
            "displayName": display_name,
            "properties": {
                "diarizationEnabled": True,
                "diarization": {
                    "speakers": {
                        "minCount": 1,
                        "maxCount": 7
                    }
                },
                "wordLevelTimestampsEnabled": True,
                "punctuationMode": "DictatedAndAutomatic",
                "profanityFilterMode": "Masked"
            }
        }

        try:
            response = requests.post(endpoint, headers=headers, json=data)
            response.raise_for_status()

            result = response.json()
            transcription_url = result.get("self")
            transcription_id = transcription_url.split("/")[-1] if transcription_url else "unknown"

            logger.info(f"Transcription job created: {transcription_id}")
            logger.info(f"Status: {result.get('status', 'Unknown')}")

            return transcription_url

        except requests.exceptions.HTTPError as e:
            logger.error(f"Azure Speech API error: {e.response.status_code} - {e.response.text}")
            raise
        except Exception as e:
            logger.error(f"Failed to start transcription: {type(e).__name__}: {str(e)}")
            raise

    async def get_transcription_status(self, transcription_url: str) -> dict:
        """Get transcription job status"""
        transcription_id = transcription_url.split("/")[-1] if transcription_url else "unknown"
        logger.debug(f"Querying transcription status: {transcription_id}")

        headers = {
            "Ocp-Apim-Subscription-Key": self.subscription_key
        }

        try:
            response = requests.get(transcription_url, headers=headers)
            response.raise_for_status()

            result = response.json()
            status = result.get("status")
            converted_status = self._convert_status(status)

            logger.info(f"Transcription {transcription_id}: {status} -> {converted_status}")

            error_info = None
            if status == "Failed":
                properties = result.get("properties", {})
                error = properties.get("error", {})
                if error:
                    error_info = f"{error.get('code', 'Unknown')}: {error.get('message', 'No message')}"
                    logger.error(f"Transcription failed: {error_info}")

            return {
                "TranscriptionJobStatus": converted_status,
                "CreationTime": result.get("createdDateTime"),
                "StartTime": result.get("createdDateTime"),
                "CompletionTime": result.get("lastActionDateTime") if status == "Succeeded" else None,
                "TranscriptionUrl": transcription_url,
                "ResultsUrl": result.get("links", {}).get("files"),
                "FailureReason": error_info
            }

        except Exception as e:
            logger.error(f"Failed to get transcription status: {type(e).__name__}: {str(e)}")
            raise

    def _convert_status(self, azure_status: str) -> str:
        """Convert Azure status to unified status"""
        status_map = {
            "NotStarted": "QUEUED",
            "Running": "IN_PROGRESS",
            "Succeeded": "COMPLETED",
            "Failed": "FAILED"
        }
        return status_map.get(azure_status, "UNKNOWN")

    async def download_and_save_results(
        self,
        transcription_url: str,
        output_container: str,
        output_blob_path: str
    ) -> str:
        """Download transcription results and save to Blob Storage"""
        logger.info(f"Downloading transcription results: {transcription_url}")

        # 1. Get results URL
        status_info = await self.get_transcription_status(transcription_url)
        files_url = status_info.get("ResultsUrl")

        if not files_url:
            raise ValueError("No results URL found")

        headers = {
            "Ocp-Apim-Subscription-Key": self.subscription_key
        }

        # 2. Get file list
        response = requests.get(files_url, headers=headers)
        response.raise_for_status()

        files_data = response.json()
        files = files_data.get("values", [])
        logger.info(f"Found {len(files)} files in transcription job")

        # 3. Find transcription result file
        result_file = None
        for file in files:
            if file.get("kind") == "Transcription":
                result_file = file
                break

        if not result_file:
            raise ValueError("No transcription result file found")

        # 4. Download result
        content_url = result_file.get("links", {}).get("contentUrl")
        if not content_url:
            raise ValueError("No content URL found")

        result_response = requests.get(content_url)
        result_response.raise_for_status()

        result_json = result_response.json()
        logger.info(f"Downloaded transcription result: {len(json.dumps(result_json))} bytes")

        # 5. Save to Blob Storage
        from app.services.blob_storage_service import BlobStorageService
        blob_service = BlobStorageService()
        
        json_data = json.dumps(result_json, ensure_ascii=False, indent=2).encode('utf-8')
        await blob_service.upload_blob(
            output_container,
            output_blob_path,
            json_data,
            content_type="application/json"
        )

        logger.info(f"Transcription results saved: {output_container}/{output_blob_path}")
        return f"{output_container}/{output_blob_path}"


_azure_speech_service: Optional[AzureSpeechService] = None


def get_azure_speech_service() -> AzureSpeechService:
    """Get Azure Speech Service singleton"""
    global _azure_speech_service
    if _azure_speech_service is None:
        _azure_speech_service = AzureSpeechService()
    return _azure_speech_service
