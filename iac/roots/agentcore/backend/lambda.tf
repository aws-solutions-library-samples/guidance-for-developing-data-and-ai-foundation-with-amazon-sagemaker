// Copyright 2025 Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: MIT-0

# ---------------------------------------------------------------------------
# S3 bucket for Lambda deployment packages
# ---------------------------------------------------------------------------

module "lambda_bucket" {
  source = "../../../templates/modules/bucket"

  APP     = var.APP
  ENV     = var.ENV
  NAME    = "agentcore-lambda"
  USAGE   = "agentcore-lambda"
  CMK_ARN = module.lambda_kms_key.arn
}

# ---------------------------------------------------------------------------
# ZIP archives
# ---------------------------------------------------------------------------

data "archive_file" "get_databases" {
  type        = "zip"
  source_file = "${path.module}/lambda-functions/get_databases.py"
  output_path = "${path.module}/lambda-functions/get_databases.zip"
}

data "archive_file" "get_database_tables" {
  type        = "zip"
  source_file = "${path.module}/lambda-functions/get_database_tables.py"
  output_path = "${path.module}/lambda-functions/get_database_tables.zip"
}

data "archive_file" "execute_query" {
  type        = "zip"
  source_file = "${path.module}/lambda-functions/execute_query.py"
  output_path = "${path.module}/lambda-functions/execute_query.zip"
}

data "archive_file" "web_search" {
  type        = "zip"
  source_file = "${path.module}/lambda-functions/web_search.py"
  output_path = "${path.module}/lambda-functions/web_search.zip"
}

# ---------------------------------------------------------------------------
# Upload ZIPs to S3
# ---------------------------------------------------------------------------

resource "aws_s3_object" "get_databases" {
  bucket = module.lambda_bucket.bucket_id
  key    = "get_databases.zip"
  source = data.archive_file.get_databases.output_path
  etag   = data.archive_file.get_databases.output_md5
  #checkov:skip=CKV_AWS_186: "Ensure S3 bucket Object is encrypted by KMS using a customer managed Key (CMK)"
}

resource "aws_s3_object" "get_database_tables" {
  bucket = module.lambda_bucket.bucket_id
  key    = "get_database_tables.zip"
  source = data.archive_file.get_database_tables.output_path
  etag   = data.archive_file.get_database_tables.output_md5
  #checkov:skip=CKV_AWS_186: "Ensure S3 bucket Object is encrypted by KMS using a customer managed Key (CMK)"
}

resource "aws_s3_object" "execute_query" {
  bucket = module.lambda_bucket.bucket_id
  key    = "execute_query.zip"
  source = data.archive_file.execute_query.output_path
  etag   = data.archive_file.execute_query.output_md5
  #checkov:skip=CKV_AWS_186: "Ensure S3 bucket Object is encrypted by KMS using a customer managed Key (CMK)"
}

resource "aws_s3_object" "web_search" {
  bucket = module.lambda_bucket.bucket_id
  key    = "web_search.zip"
  source = data.archive_file.web_search.output_path
  etag   = data.archive_file.web_search.output_md5
  #checkov:skip=CKV_AWS_186: "Ensure S3 bucket Object is encrypted by KMS using a customer managed Key (CMK)"
}

# ---------------------------------------------------------------------------
# Lambda functions
# ---------------------------------------------------------------------------

# Log groups for the four tool Lambdas, encrypted with the foundation CloudWatch
# key. Lambda would otherwise create them on first invocation with no retention,
# so they would never expire and would be left behind by terraform destroy. Each
# function depends on its log group so Terraform creates the group first and
# deletes it after the function.
locals {
  lambda_log_groups = {
    for fn in ["get-databases", "get-database-tables", "execute-query", "web-search"] :
    fn => "/aws/lambda/${var.APP}-${var.ENV}-${fn}"
  }
}

# If a group with one of these names already exists, for example one that
# Lambda created on an earlier invocation, import it so the apply adopts it
# (keeping its logs) and applies the retention, instead of failing with
# ResourceAlreadyExistsException. When none exist, nothing is imported. Once a
# group is in state, its import is a no-op.
data "aws_cloudwatch_log_groups" "existing_lambda" {
  log_group_name_prefix = "/aws/lambda/${var.APP}-${var.ENV}-"
}

import {
  for_each = {
    for fn, name in local.lambda_log_groups : fn => name
    if contains(data.aws_cloudwatch_log_groups.existing_lambda.log_group_names, name)
  }
  to = aws_cloudwatch_log_group.lambda[each.key]
  id = each.value
}

resource "aws_cloudwatch_log_group" "lambda" {
  #checkov:skip=CKV_AWS_338: "14-day retention limits how long user prompts and generated SQL are kept"
  for_each = local.lambda_log_groups

  name              = each.value
  retention_in_days = 14
  kms_key_id        = data.aws_kms_key.cloudwatch_key.arn

  tags = {
    Application = var.APP
    Environment = var.ENV
    Usage       = "agentcore"
  }
}

resource "aws_lambda_function" "get_databases" {
  #checkov:skip=CKV_AWS_116: "Invoked synchronously; a DLQ only applies to asynchronous invocations"
  #checkov:skip=CKV_AWS_173: "Sets the module KMS key but has no environment variables; applies show no drift"
  #checkov:skip=CKV_AWS_272: "Code signing not required"

  function_name = "${var.APP}-${var.ENV}-get-databases"
  description   = "Returns the list of Glue databases via Athena"
  role          = aws_iam_role.agentcore_lambda_role.arn
  handler       = "get_databases.lambda_handler"
  runtime       = "python3.13"
  timeout       = 60
  memory_size   = 256
  publish       = true

  s3_bucket        = module.lambda_bucket.bucket_id
  s3_key           = aws_s3_object.get_databases.key
  source_code_hash = data.archive_file.get_databases.output_base64sha256

  kms_key_arn                    = module.lambda_kms_key.arn
  reserved_concurrent_executions = 3

  tracing_config {
    mode = "Active"
  }

  tags = {
    Application = var.APP
    Environment = var.ENV
    Usage       = "agentcore"
  }

  depends_on = [aws_cloudwatch_log_group.lambda["get-databases"]]
}

resource "aws_lambda_function" "get_database_tables" {
  #checkov:skip=CKV_AWS_116: "Invoked synchronously; a DLQ only applies to asynchronous invocations"
  #checkov:skip=CKV_AWS_173: "Sets the module KMS key but has no environment variables; applies show no drift"
  #checkov:skip=CKV_AWS_272: "Code signing not required"

  function_name = "${var.APP}-${var.ENV}-get-database-tables"
  description   = "Returns table schemas from a Glue database, filtered to iceberg tables"
  role          = aws_iam_role.agentcore_lambda_role.arn
  handler       = "get_database_tables.lambda_handler"
  runtime       = "python3.13"
  timeout       = 60
  memory_size   = 256
  publish       = true

  s3_bucket        = module.lambda_bucket.bucket_id
  s3_key           = aws_s3_object.get_database_tables.key
  source_code_hash = data.archive_file.get_database_tables.output_base64sha256

  kms_key_arn                    = module.lambda_kms_key.arn
  reserved_concurrent_executions = 3

  tracing_config {
    mode = "Active"
  }

  tags = {
    Application = var.APP
    Environment = var.ENV
    Usage       = "agentcore"
  }

  depends_on = [aws_cloudwatch_log_group.lambda["get-database-tables"]]
}

resource "aws_lambda_function" "execute_query" {
  #checkov:skip=CKV_AWS_116: "Invoked synchronously; a DLQ only applies to asynchronous invocations"
  #checkov:skip=CKV_AWS_272: "Code signing not required"

  function_name = "${var.APP}-${var.ENV}-execute-query"
  description   = "Executes a SQL query against a Glue table using Athena"
  role          = aws_iam_role.agentcore_lambda_role.arn
  handler       = "execute_query.lambda_handler"
  runtime       = "python3.13"
  timeout       = 60
  memory_size   = 256
  publish       = true

  s3_bucket        = module.lambda_bucket.bucket_id
  s3_key           = aws_s3_object.execute_query.key
  source_code_hash = data.archive_file.execute_query.output_base64sha256

  kms_key_arn                    = module.lambda_kms_key.arn
  reserved_concurrent_executions = 3

  environment {
    variables = {
      ATHENA_OUTPUT_BUCKET = "s3://${local.athena_output_bucket}/"
      ATHENA_WORKGROUP     = local.athena_workgroup
    }
  }

  tracing_config {
    mode = "Active"
  }

  tags = {
    Application = var.APP
    Environment = var.ENV
    Usage       = "agentcore"
  }

  depends_on = [aws_cloudwatch_log_group.lambda["execute-query"]]
}

resource "aws_lambda_function" "web_search" {
  #checkov:skip=CKV_AWS_116: "Invoked synchronously; a DLQ only applies to asynchronous invocations"
  #checkov:skip=CKV_AWS_173: "Sets the module KMS key but has no environment variables; applies show no drift"
  #checkov:skip=CKV_AWS_272: "Code signing not required"

  function_name = "${var.APP}-${var.ENV}-web-search"
  description   = "Searches the web using DuckDuckGo for updated information"
  role          = aws_iam_role.agentcore_lambda_role.arn
  handler       = "web_search.lambda_handler"
  runtime       = "python3.13"
  timeout       = 60
  memory_size   = 256
  publish       = true

  s3_bucket        = module.lambda_bucket.bucket_id
  s3_key           = aws_s3_object.web_search.key
  source_code_hash = data.archive_file.web_search.output_base64sha256

  kms_key_arn                    = module.lambda_kms_key.arn
  reserved_concurrent_executions = 3

  layers = [aws_lambda_layer_version.ddgs.arn]

  tracing_config {
    mode = "Active"
  }

  tags = {
    Application = var.APP
    Environment = var.ENV
    Usage       = "agentcore"
  }

  depends_on = [aws_cloudwatch_log_group.lambda["web-search"]]
}

# ---------------------------------------------------------------------------
# Lambda layer for ddgs (DuckDuckGo Search) dependency
#
# `make build-agentcore-layers` (run by `make deploy-agentcore-backend`)
# installs the pinned packages and writes lambda-layers/ddgs.zip. Terraform
# only publishes that zip; it runs no build steps of its own.
#
# The layer is republished only when ddgs-requirements.txt changes, so applies
# stay idempotent and layer versions do not accumulate. Terraform reads the
# zip only when it publishes a new version, so a clone that never built the
# layer (another machine, CI, or after git clean) can still plan, apply with
# no changes, and destroy.
#
# ddgs-requirements.txt sits outside the ddgs/ directory on purpose, since
# that directory is what gets archived into the layer.
# ---------------------------------------------------------------------------

# Changes when the pinned requirements change, which republishes the layer.
resource "terraform_data" "ddgs_requirements" {
  input = filemd5("${path.module}/lambda-layers/ddgs-requirements.txt")
}

resource "aws_lambda_layer_version" "ddgs" {
  layer_name          = "${var.APP}-${var.ENV}-ddgs"
  filename            = "${path.module}/lambda-layers/ddgs.zip"
  compatible_runtimes = ["python3.13"]

  lifecycle {
    replace_triggered_by = [terraform_data.ddgs_requirements]
  }
}
