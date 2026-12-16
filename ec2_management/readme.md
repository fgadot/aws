# Easy EC2 Management through Console / Terminal

A simple terminal-based EC2 manager for AWS.

This script lets you list, start, and stop EC2 instances without having to remember long AWS CLI commands or EC2 instance IDs.

## Features

- List EC2 instances
- Start EC2 instances
- Stop EC2 instances
- Select instances from a numbered menu
- Uses your existing AWS login/profile

## Requirements

- Python 3.10+
- AWS CLI configured on your machine
- AWS permissions to describe, start, and stop EC2 instances

## AWS Login

Before running the tool, make sure you are logged in to AWS.

For AWS SSO:

```bash
aws sso login
