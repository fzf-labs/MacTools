# Object Storage Upload

Open the plugin's settings and add an upload destination. The upload window lets you switch the default destination. The menu-bar action, Launcher action, and existing shortcut upload to that destination. MacTools shows the destination before asking you to confirm the file name.

Existing Cloudflare R2 settings and shortcuts carry over. If an existing R2 destination is ready to use, it starts as the default.

| Provider | Destination fields and credentials |
| --- | --- |
| Cloudflare R2 | Account ID, bucket, and R2 S3 API access key pair. |
| Alibaba Cloud OSS | Bucket, region ID such as `cn-hangzhou`, and OSS access key pair. Enter the HTTPS URL of a domain bound to the bucket when OSS requires one. |
| Tencent Cloud COS | Full bucket name including its APPID suffix, region ID such as `ap-guangzhou`, and COS SecretId and SecretKey. |
| Huawei Cloud OBS | Bucket, region ID such as `cn-north-4`, and OBS access key pair. |
| Amazon S3 | General-purpose bucket, region ID such as `us-east-1`, and IAM access key pair. Include `s3:GetObject` and `s3:PutObject` on the object paths and `s3:ListBucket` on the bucket so S3 can return 404 for missing objects during the overwrite check. |
| Google Cloud Storage | Bucket and the Cloud Storage HMAC access ID and secret. Grant the associated account permission to read and write objects. |
| Azure Blob Storage | Storage account on the Azure global cloud, container, and a container-scoped SAS token with read and write permissions. Paste the token query string from the Azure portal. |

MacTools saves secret keys and SAS tokens in macOS Keychain. Additional destinations and the default selection are local to the Mac. Existing portable backups can still restore the original R2 bucket, object prefix, and public access address.

A public access address is optional. Enter the base URL that already serves files from the bucket or container, such as a CDN domain. MacTools uses it to generate share links after upload. To recover from an expired Azure SAS token, replace it in the destination's settings and retry.
