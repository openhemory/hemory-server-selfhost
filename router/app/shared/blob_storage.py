"""
Blob Storage Service - Azure Blob / R2 存储
"""
from datetime import datetime, timedelta
from typing import Optional

from app.shared.config import get_config
from app.shared.logger import setup_logger

logger = setup_logger("services.blob_storage")


class BlobStorageService:
    def __init__(self):
        self.config = get_config()
        self._blob_service_client = None
    
    @property
    def blob_service_client(self):
        if self._blob_service_client is None:
            from azure.storage.blob import BlobServiceClient
            conn_str = self.config.azure.storage.connection_string
            if conn_str:
                self._blob_service_client = BlobServiceClient.from_connection_string(conn_str)
            else:
                logger.warning("Azure Storage connection string not configured")
        return self._blob_service_client
    
    def generate_upload_sas_url(self, blob_path: str, content_type: str = "audio/m4a") -> str:
        """生成上传 SAS URL (15分钟有效)"""
        from azure.storage.blob import generate_blob_sas, BlobSasPermissions
        
        container = self.config.azure.storage.audio_container
        account_name = self.config.azure.storage.account_name
        account_key = self.config.azure.storage.account_key
        
        if not account_name or not account_key:
            # 从连接字符串解析
            conn_str = self.config.azure.storage.connection_string
            if conn_str:
                parts = dict(item.split("=", 1) for item in conn_str.split(";") if "=" in item)
                account_name = parts.get("AccountName")
                account_key = parts.get("AccountKey")
        
        sas_token = generate_blob_sas(
            account_name=account_name,
            container_name=container,
            blob_name=blob_path,
            account_key=account_key,
            permission=BlobSasPermissions(write=True, create=True),
            expiry=datetime.utcnow() + timedelta(minutes=15),
            content_type=content_type
        )
        
        url = f"https://{account_name}.blob.core.windows.net/{container}/{blob_path}?{sas_token}"
        logger.debug(f"Generated upload SAS URL for: {blob_path}")
        return url
    
    def generate_download_sas_url(self, blob_path: str) -> str:
        """生成下载 SAS URL (15分钟有效)"""
        from azure.storage.blob import generate_blob_sas, BlobSasPermissions
        
        container = self.config.azure.storage.transcripts_container
        account_name = self.config.azure.storage.account_name
        account_key = self.config.azure.storage.account_key
        
        if not account_name or not account_key:
            conn_str = self.config.azure.storage.connection_string
            if conn_str:
                parts = dict(item.split("=", 1) for item in conn_str.split(";") if "=" in item)
                account_name = parts.get("AccountName")
                account_key = parts.get("AccountKey")
        
        sas_token = generate_blob_sas(
            account_name=account_name,
            container_name=container,
            blob_name=blob_path,
            account_key=account_key,
            permission=BlobSasPermissions(read=True),
            expiry=datetime.utcnow() + timedelta(minutes=15)
        )
        
        url = f"https://{account_name}.blob.core.windows.net/{container}/{blob_path}?{sas_token}"
        logger.debug(f"Generated download SAS URL for: {blob_path}")
        return url
    
    async def upload_blob(self, container: str, blob_path: str, data: bytes, content_type: str = None):
        """直接上传数据到 Blob"""
        container_client = self.blob_service_client.get_container_client(container)
        blob_client = container_client.get_blob_client(blob_path)
        blob_client.upload_blob(data, overwrite=True, content_type=content_type)
        logger.info(f"Uploaded blob: {container}/{blob_path}")
    
    async def download_blob(self, container: str, blob_path: str) -> bytes:
        """下载 Blob 数据"""
        container_client = self.blob_service_client.get_container_client(container)
        blob_client = container_client.get_blob_client(blob_path)
        return blob_client.download_blob().readall()
