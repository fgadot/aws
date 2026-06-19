#!/usr/bin/env python3

import sys
import os
import shutil

# ── Python version check ───────────────────────────────────────────────────────
MIN_VERSION = (3, 10)

if sys.version_info < MIN_VERSION:
    print(
        f"[setup] Python {MIN_VERSION[0]}.{MIN_VERSION[1]}+ is required "
        f"(you have {sys.version_info.major}.{sys.version_info.minor})"
    )
    sys.exit(1)

try:
    import boto3
    from botocore.exceptions import BotoCoreError, ClientError, NoCredentialsError
except ImportError:
    print("[setup] Missing required Python package: boto3")
    print()
    print("Do not run this script directly with:")
    print("  python aws.py")
    print()
    print("Run it with:")
    print("  ./run.sh")
    print()
    print("The run.sh launcher will create the virtual environment and install boto3.")
    sys.exit(1)


# ── AWS EC2 client ─────────────────────────────────────────────────────────────
try:
    ec2 = boto3.client("ec2")
except Exception as e:
    print("[aws] ERROR: Could not create EC2 client.")
    print(f"[aws] Details: {e}")
    print()
    print("Make sure you are logged in to AWS.")
    print("For AWS SSO, run:")
    print("  aws sso login")
    print()
    print("Then try again:")
    print("  ./run.sh")
    sys.exit(1)


USE_COLOR = sys.stdout.isatty() and os.environ.get("NO_COLOR") is None


def zebra(line: str, row_num: int) -> str:
    """Return a zebra-striped terminal line if color is supported."""
    if not USE_COLOR:
        return line

    term_width = shutil.get_terminal_size((120, 20)).columns
    line = line.ljust(term_width)

    bg = "48;5;236" if (row_num % 2) else "48;5;238"
    fg = "38;5;255"

    return f"\033[{bg};{fg}m{line}\033[0m"


def get_instance_name(instance: dict) -> str:
    """Return the EC2 instance Name tag, or 'No Name' if none exists."""
    for tag in instance.get("Tags", []):
        if tag.get("Key") == "Name":
            return tag.get("Value", "No Name")

    return "No Name"


def list_instances():
    """List EC2 instances and return a numbered list of instance IDs."""
    try:
        response = ec2.describe_instances()
    except NoCredentialsError:
        print("[aws] ERROR: No AWS credentials found.")
        print("Run:")
        print("  aws sso login")
        print()
        print("Or configure AWS credentials with:")
        print("  aws configure")
        return []
    except ClientError as e:
        print("[aws] ERROR: AWS rejected the request.")
        print(f"[aws] Details: {e}")
        return []
    except BotoCoreError as e:
        print("[aws] ERROR: Could not communicate with AWS.")
        print(f"[aws] Details: {e}")
        return []

    instances = []

    print("\n===================================================================")
    print(" EC2 Instances:")
    print("===================================================================")
    print(f"{'No.':<4} {'Instance ID':<20} {'State':<12} {'Private IP':<15} {'Name'}")
    print("-------------------------------------------------------------------")

    index = 1

    for reservation in response.get("Reservations", []):
        for instance in reservation.get("Instances", []):
            instance_id = instance.get("InstanceId", "N/A")
            state = instance.get("State", {}).get("Name", "unknown")
            private_ip = instance.get("PrivateIpAddress", "N/A")
            name = get_instance_name(instance)

            instances.append((index, instance_id, state, private_ip, name))

            row = f"{index:<4} {instance_id:<20} {state:<12} {private_ip:<15} {name}"
            print(zebra(row, index))

            index += 1

    if not instances:
        print("No EC2 instances found.")

    print("===================================================================")

    return instances


def select_instances(instances, action):
    """Ask the user to select one or more EC2 instances."""
    if not instances:
        print("No instances available.")
        return []

    raw = input(
        f"Enter the number(s) of the instance(s) to {action} "
        f"(space-separated): "
    ).strip()

    if not raw:
        print("No selection made.")
        return []

    selected_ids = []
    invalid = []

    for token in raw.split():
        try:
            selection = int(token)
            match = next((item for item in instances if item[0] == selection), None)

            if match:
                selected_ids.append(match[1])
            else:
                invalid.append(token)

        except ValueError:
            invalid.append(token)

    if invalid:
        print(f"Ignored invalid selections: {', '.join(invalid)}")

    return selected_ids


def start_instance():
    """Start selected EC2 instances."""
    instances = list_instances()
    instance_ids = select_instances(instances, "start")

    if not instance_ids:
        return

    try:
        ec2.start_instances(InstanceIds=instance_ids)
        print(f"Starting {len(instance_ids)} instance(s): {', '.join(instance_ids)}")
    except ClientError as e:
        print("[aws] ERROR: Could not start instance(s).")
        print(f"[aws] Details: {e}")
    except BotoCoreError as e:
        print("[aws] ERROR: Could not communicate with AWS.")
        print(f"[aws] Details: {e}")


def stop_instance():
    """Stop selected EC2 instances."""
    instances = list_instances()
    instance_ids = select_instances(instances, "stop")

    if not instance_ids:
        return

    try:
        ec2.stop_instances(InstanceIds=instance_ids)
        print(f"Stopping {len(instance_ids)} instance(s): {', '.join(instance_ids)}")
    except ClientError as e:
        print("[aws] ERROR: Could not stop instance(s).")
        print(f"[aws] Details: {e}")
    except BotoCoreError as e:
        print("[aws] ERROR: Could not communicate with AWS.")
        print(f"[aws] Details: {e}")


def main():
    while True:
        print("\n=============================")
        print("EC2 Instance Manager")
        print("=============================")
        print("1. List EC2 Instances")
        print("2. Start EC2 Instance(s)")
        print("3. Stop EC2 Instance(s)")
        print("0. Exit")
        print("=============================")

        choice = input("Choose an option: ").strip()

        if choice == "0":
            print("Exiting...")
            break

        elif choice == "1":
            list_instances()

        elif choice == "2":
            start_instance()

        elif choice == "3":
            stop_instance()

        else:
            print("Invalid option. Please try again.")


if __name__ == "__main__":
    main()