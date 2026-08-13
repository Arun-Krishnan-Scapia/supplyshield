import hashlib
import hmac
import json
import logging
import os
from datetime import datetime, timezone

import boto3

logger = logging.getLogger()
logger.setLevel(logging.INFO)

SQS_QUEUE_URL = os.environ["SQS_QUEUE_URL"]
WEBHOOK_SECRET_ARN = os.environ["WEBHOOK_SECRET_ARN"]

DEPENDENCY_FILES = {
    "build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts", "pom.xml",
    "package.json", "package-lock.json", "yarn.lock", "pnpm-lock.yaml",
    "requirements.txt", "Pipfile", "Pipfile.lock", "pyproject.toml", "poetry.lock", "setup.py", "setup.cfg",
    "go.mod", "go.sum",
    "Gemfile", "Gemfile.lock",
}

_cached_secret = None


def get_webhook_secret():
    global _cached_secret
    if _cached_secret:
        return _cached_secret
    client = boto3.client("secretsmanager", region_name=os.environ.get("AWS_REGION", "ap-south-1"))
    _cached_secret = client.get_secret_value(SecretId=WEBHOOK_SECRET_ARN)["SecretString"]
    return _cached_secret


def verify_signature(payload_body, signature_header, secret):
    if not signature_header:
        return False
    expected = "sha256=" + hmac.new(secret.encode(), payload_body, hashlib.sha256).hexdigest()
    return hmac.compare_digest(expected, signature_header)


def is_dependency_file(path):
    basename = os.path.basename(path)
    if basename in DEPENDENCY_FILES:
        return True
    if path.startswith(".github/workflows/") and basename.endswith((".yml", ".yaml")):
        return True
    return False


def has_dependency_changes(commits):
    for commit in commits:
        for file_path in commit.get("added", []) + commit.get("modified", []) + commit.get("removed", []):
            if is_dependency_file(file_path):
                return True
    return False


def build_scan_message(payload):
    return {
        "repository": {
            "url": f"git@github.com:{payload['repository']['full_name']}.git",
            "commit": payload["after"],
            "tag": payload["after"][:10],
        },
        "job_url": payload.get("compare", f"https://github.com/{payload['repository']['full_name']}"),
        "aws_environment": "prod",
        "buildx_enabled": "0",
        "ecr_image": [],
        "type": "Bridge",
        "timestamp": datetime.now(timezone.utc).strftime("%Y-%m-%d-%H:%M:%S"),
    }


def handler(event, context):
    headers = event.get("headers", {})
    body = event.get("body", "")
    is_base64 = event.get("isBase64Encoded", False)

    if is_base64:
        import base64
        raw_body = base64.b64decode(body)
    else:
        raw_body = body.encode() if isinstance(body, str) else body

    github_event = headers.get("x-github-event", "")
    signature = headers.get("x-hub-signature-256", "")

    secret = get_webhook_secret()
    if not verify_signature(raw_body, signature, secret):
        logger.warning("Invalid webhook signature")
        return {"statusCode": 401, "body": json.dumps({"error": "invalid signature"})}

    if github_event != "push":
        return {"statusCode": 200, "body": json.dumps({"message": f"ignored event: {github_event}"})}

    try:
        payload = json.loads(raw_body)
    except json.JSONDecodeError:
        logger.error("Failed to parse webhook payload")
        return {"statusCode": 400, "body": json.dumps({"error": "invalid json"})}

    if payload.get("deleted", False):
        return {"statusCode": 200, "body": json.dumps({"message": "branch deletion, skipped"})}

    if payload.get("after", "").startswith("0000000"):
        return {"statusCode": 200, "body": json.dumps({"message": "null commit, skipped"})}

    default_branch = payload.get("repository", {}).get("default_branch", "main")
    ref = payload.get("ref", "")
    if ref != f"refs/heads/{default_branch}":
        return {"statusCode": 200, "body": json.dumps({"message": f"not default branch ({ref}), skipped"})}

    repo_name = payload.get("repository", {}).get("full_name", "unknown")

    if payload.get("repository", {}).get("archived", False):
        logger.info(f"{repo_name}: archived repo, skipped")
        return {"statusCode": 200, "body": json.dumps({"message": "archived repo, skipped"})}

    message = build_scan_message(payload)
    logger.info(f"{repo_name}: push to default branch, queueing scan for {message['repository']['commit'][:10]}")

    sqs = boto3.client("sqs", region_name=os.environ.get("AWS_REGION", "ap-south-1"))
    sqs.send_message(QueueUrl=SQS_QUEUE_URL, MessageBody=json.dumps(message))

    return {
        "statusCode": 200,
        "body": json.dumps({"message": "scan queued", "repo": repo_name, "commit": message["repository"]["tag"]}),
    }
