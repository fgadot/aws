#!/bin/bash

# AWS GLACIER WIPE OUT
# 2024.04.18 - VERSION 1.0
# Made by Frank Gadot <fgadot@icloud.com>
# This script totally wipes out ALL of your AWS GLACIER Vaults




# Define color variables
RED='\033[1;31m'
GREEN='\033[1;32m'
YELLOW='\033[1;33m'
GRAY='\033[1;37m'
MAGENTA='\033[1;35m'
CYAN='\033[1;36m'
WHITE='\033[1;37m'
NC='\033[0m' # No Color

accountID=""
totalNumberOfVaults=0

# Where the script keeps its progress, so it can be stopped and run again
progressDir="progress.tmp"

# One entry per vault
vault=()
stage=()
progressFile=()
emptiedAt=()

function presentation() {
  for (( i = 0; i < 5; i++ )); do
    echo -e "\n"
  done
  echo -e "${YELLOW}****************************"
  echo -e "${YELLOW}*** AWS GLACIER Wipe out ***"
  echo -e "${YELLOW}****************************"
}


# Check for AWS CLI
function check_aws_cli() {
  echo -ne "${CYAN}* Checking for AWS CLI: "
  if command -v aws &>/dev/null; then
      echo -e "${GREEN}installed."
  else
      echo -e "${RED}not installed. ${CYAN}"
      echo -e "${YELLOW}Please install it before proceeding.\n See https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html\n\n"
      exit 1
  fi
}

# Prompt user for account ID and make sure it is numbers only
function prompt_account_id() {
  # Check if a file accountid exist
  if [ -f "accountid" ]; then
      accountID=$(grep -oE '[0-9]{12}' "accountid")

      # Check if there is a value in it
      if [ -n "$accountID" ]; then
          echo -e "${GREEN}* Account ID read from file: ${YELLOW}$accountID"
      else
          echo -e "${RED}* No account ID found in the file. Either delete the file, or enter a single line with your AWS Account ID"
          exit 1
      fi
  else
    while true; do
    echo -en "\n${GREEN}* Enter your account ID (digits only): "
    read -r input_account_id
    if [[ $input_account_id =~ ^[0-9]+$ ]]; then
        accountID="$input_account_id"
        break
    else
        echo -e "${RED}Error: Account ID must contain only digits.\n"
    fi
  done

  fi
}


# Run an AWS command. The result goes in awsOutput, the error (if any) in awsError.
# If AWS can't be reached we wait and try again, so a short outage doesn't end the script.
function run_aws() {
  while true; do
    if awsOutput=$(aws "$@" 2>"$errorFile" </dev/null); then
      awsError=""
      return 0
    fi
    awsError=$(tr '\n' ' ' < "$errorFile" | sed -e 's/aws: \[ERROR\]: //' -e 's/Additional error details:.*//' -e 's/^ *//')

    case "$awsError" in
      *"Could not connect"*|*"Connection was closed"*|*"timeout on endpoint"*|*RequestTimeout*|*Throttling*|*ServiceUnavailable*|*InternalServerError*|*InternalFailure*)
        echo -e "${GRAY}* $(date): can't reach AWS right now, trying again in 1 minute. (${awsError})"
        sleep 60
        ;;
      *)
        return 1
        ;;
    esac
  done
}


# Stop on a real problem. Progress is kept, so the next run continues from there.
function stop_script() {
  echo -e "\n${RED}* $1"
  echo -e "${YELLOW}* Your progress is saved. Run the script again and it will continue from here.${NC}"
  exit 1
}


# Forget what we saved about a vault
function clear_progress() {
  rm -f "$1.job" "$1.inventory" "$1.ids.part" "$1.ids" "$1.deleted" "$1.emptied"
}


# Did archives show up in a vault after it was emptied?
# $1 = archives counted by AWS, $2 = date of that count, $3 = when the vault was emptied
# A count can start before our last deletion and finish after it, and so still include deleted
# archives. AWS counts again within a day or so, so we give it 2 days before believing it.
function was_refilled() {
  local twoDaysAgo
  [[ $1 -gt 0 && "$2" > "$3" ]] || return 1
  # macOS first, then Linux
  twoDaysAgo=$(date -u -v-2d +%Y-%m-%dT%H:%M:%S.000Z 2>/dev/null || date -u -d '2 days ago' +%Y-%m-%dT%H:%M:%S.000Z)
  [[ "$3" < "$twoDaysAgo" ]]
}


# List the vaults, and figure out which step each one is at:
#   inventory = we still need the list of its archives
#   archives  = we have the list, and still have archives to delete
#   vault     = it is empty, only the vault itself is left to delete
function list_vaults()
{
  if ! run_aws glacier list-vaults --account-id="${accountID}" --query 'VaultList[].[VaultName,NumberOfArchives,LastInventoryDate,VaultARN]' --output text; then
    stop_script "Could not list your vaults: ${awsError}"
  fi

  mkdir -p "$progressDir"
  totalNumberOfVaults=0
  local name archives inventoryDate arn file
  while IFS=$'\t' read -r name archives inventoryDate arn; do
    [[ -n $arn ]] || continue
    # AWS answers "None" when it has never made an inventory of the vault
    [[ $archives == "None" ]] && archives=0
    [[ $inventoryDate == "None" ]] && inventoryDate=""

    totalNumberOfVaults=$((totalNumberOfVaults + 1))
    # region_account_name, so that two accounts or regions never get mixed up
    file=$(echo "${arn#arn:*:glacier:}" | sed -e 's/:vaults\//_/' -e 's/:/_/')
    file="${progressDir}/${file}"
    vault[totalNumberOfVaults]="$name"
    progressFile[totalNumberOfVaults]="$file"
    emptiedAt[totalNumberOfVaults]="$inventoryDate"

    # We emptied this vault, but there are archives in it again: our list is outdated
    if [[ -s "$file.emptied" ]] && was_refilled "$archives" "$inventoryDate" "$(cat "$file.emptied")"; then
      clear_progress "$file"
    fi

    if [[ -s "$file.emptied" ]]; then
      stage[totalNumberOfVaults]="vault"
      emptiedAt[totalNumberOfVaults]=$(cat "$file.emptied")
    elif [[ $archives -eq 0 ]]; then
      stage[totalNumberOfVaults]="vault"
    elif [[ -s "$file.ids" ]]; then
      stage[totalNumberOfVaults]="archives"
    else
      stage[totalNumberOfVaults]="inventory"
    fi
  done <<< "$awsOutput"

  echo -ne "${CYAN}* Found ${totalNumberOfVaults} vault"
  if [[ $totalNumberOfVaults -ne 1 ]]; then
    echo -e "${CYAN}s."
  else
    echo -e "${CYAN}."
  fi

  for ((counter=1; counter <= totalNumberOfVaults; counter++)); do
    echo -e "${CYAN}* VaultName[${counter}]: ${MAGENTA} ${vault[counter]}"
    case "${stage[counter]}" in
      vault)     echo -e "${GREEN}  -> Its archives are already deleted. Going straight to deleting the vault." ;;
      archives)  echo -e "${GREEN}  -> Archive deletion already started. Continuing where it stopped." ;;
      inventory) echo -e "${WHITE}  -> Needs the list of its archives first." ;;
    esac
  done
}


# True if at least one vault is at the given step
function any_vault_at() {
  local i
  for ((i=1; i <= totalNumberOfVaults; i++)); do
    [[ ${stage[i]} == "$1" ]] && return 0
  done
  return 1
}


function initiate_job() {
  any_vault_at inventory || return 0
  echo ""
  for ((counter=1; counter <= totalNumberOfVaults; counter++)); do
    [[ ${stage[counter]} == "inventory" ]] || continue
    local file="${progressFile[counter]}"

    # Did an earlier run already ask for this inventory? AWS keeps the result for about a day.
    if [[ -s "$file.job" ]]; then
      if run_aws glacier describe-job --vault-name="${vault[counter]}" --account-id="${accountID}" --job-id="$(cat "$file.job")" --query StatusCode --output text; then
        if [[ $awsOutput != "Failed" ]]; then
          echo -e "${GREEN}* Inventory already requested for vault ${MAGENTA}${vault[counter]}${GREEN}, picking it up again."
          continue
        fi
      elif [[ $awsError != *ResourceNotFoundException* ]]; then
        stop_script "Could not check the inventory job of ${vault[counter]}: ${awsError}"
      fi
    fi

    echo -e "${CYAN}* Initiating job request for vault ${MAGENTA}${vault[counter]}"
    if ! run_aws glacier initiate-job --vault-name="${vault[counter]}" --account-id="${accountID}" --job-parameters="{\"Type\":\"inventory-retrieval\"}" --query jobId --output text; then
      stop_script "Could not request the inventory of ${vault[counter]}: ${awsError}"
    fi
    echo "$awsOutput" > "$file.job"
  done
}


function check_job_completion() {
  any_vault_at inventory || return 0

  # Now let's wait for the jobs to complete their inventories
  echo -e "\n\n"
  echo -e "${WHITE}* Now let's wait until all inventory retrieval jobs are done."
  echo -e "${WHITE}* This could take a LONG time depending on how much archive you have. ${YELLOW}Minutes, hours, or even days..."
  echo -e "${WHITE}* I will check the results every 10 minutes. If you have to stop, just run the script again later and it will continue from here."
  echo -e "${RED}\t\t --= BE VERY VERY PATIENT =--\n"

  local inProgress
  while true; do
    inProgress=0
    echo -e "\n${WHITE}* Checking at $(date)"
    for ((counter=1; counter <= totalNumberOfVaults; counter++)); do
      [[ ${stage[counter]} == "inventory" ]] || continue
      if ! run_aws glacier describe-job --vault-name="${vault[counter]}" --account-id="${accountID}" --job-id="$(cat "${progressFile[counter]}.job")" --query StatusCode --output text; then
        stop_script "Could not check the inventory job of ${vault[counter]}: ${awsError}"
      fi
      echo -e "${CYAN}* Checking VAULT ${counter}: ${awsOutput}"
      case "$awsOutput" in
        Succeeded) ;;
        Failed) stop_script "AWS could not make the inventory of ${vault[counter]}." ;;
        *) inProgress=$((inProgress + 1)) ;;
      esac
    done

    # If they are all done, then we out!
    [[ $inProgress -eq 0 ]] && break

    echo -e "${GRAY}* Sleeping for 10 minutes..."
    sleep 600
  done
}


function ETA() {
  # Compute total seconds, multiply by 0.8, using awk for floating point calculations
  total_seconds=$(awk "BEGIN {print int($1 * 0.8 + 0.999999)}")  # Adding just below 1 to round up.

  # Now convert seconds into weeks, days, hours, minutes
  weeks=$((total_seconds / 604800))
  remaining_seconds=$((total_seconds % 604800))

  days=$((remaining_seconds / 86400))
  remaining_seconds=$((remaining_seconds % 86400))

  hours=$((remaining_seconds / 3600))
  remaining_seconds=$((remaining_seconds % 3600))

  minutes=$((remaining_seconds / 60))
  remaining_seconds=$((remaining_seconds % 60))

  # If there are any remaining seconds, bump the minutes count by one
  if [[ $remaining_seconds -gt 0 ]]; then
      minutes=$((minutes + 1))
  fi

  # Adjust for overflow of minutes into hours, hours into days, etc.
  if [[ $minutes -ge 60 ]]; then
      hours=$((hours + 1))
      minutes=$((minutes - 60))
  fi

  if [[ $hours -ge 24 ]]; then
      days=$((days + 1))
      hours=$((hours - 24))
  fi

  if [[ $days -ge 7 ]]; then
      weeks=$((weeks + 1))
      days=$((days - 7))
  fi

  echo -e "${YELLOW}* Total estimated time: $weeks weeks, $days days, $hours hours, $minutes minutes"
  sleep 2
}


function read_job() {
  any_vault_at inventory || return 0
  echo ""
  echo -e "${WHITE}* I'm now going to read the job outputs, and make the list of archives to delete..."
  for ((counter=1; counter <= totalNumberOfVaults; counter++)); do
    [[ ${stage[counter]} == "inventory" ]] || continue
    local file="${progressFile[counter]}"

    echo -e "${CYAN}* Getting ArchiveID for VAULT ${MAGENTA}${vault[counter]}"
    if ! run_aws glacier get-job-output --vault-name="${vault[counter]}" --account-id="${accountID}" --job-id="$(cat "$file.job")" "$file.inventory"; then
      stop_script "Could not download the inventory of ${vault[counter]}: ${awsError}"
    fi

    # One archive ID per line. Renamed only once complete, so we never resume from half a list.
    tr ',' '\n' < "$file.inventory" | sed -n 's/.*"ArchiveId":"\([^"]*\).*/\1/p' > "$file.ids.part"
    rm -f "$file.deleted"
    mv "$file.ids.part" "$file.ids"
    rm -f "$file.inventory"
    stage[counter]="archives"
  done
}


function delete_archives() {
  any_vault_at archives || return 0
  echo ""
  echo -e "${WHITE}* Starting deletion process. This might take a massive amount of time too (0.8 second/archive). ${RED}**BE PATIENT**"
  echo -e "${WHITE}* If you have to stop, just run the script again later and it will continue from here."
  echo -e "${WHITE}* STARTING DELETION IN 5 Seconds..."
  sleep 5

  local file total deleted archiveId
  for ((counter=1; counter <= totalNumberOfVaults; counter++)); do
    [[ ${stage[counter]} == "archives" ]] || continue
    file="${progressFile[counter]}"
    total=$(wc -l < "$file.ids" | tr -d ' ')
    deleted=0
    [[ -s "$file.deleted" ]] && deleted=$(cat "$file.deleted")

    echo -e "\n${CYAN}* VAULT ${counter} / ${MAGENTA}${vault[counter]}${CYAN}: ${GREEN}${total}${CYAN} archives, ${GREEN}${deleted}${CYAN} already deleted."
    ETA $((total - deleted))

    while IFS= read -r archiveId; do
      echo -e "${CYAN}* Deleting $((deleted + 1))/${total} ArchiveID ${MAGENTA}${archiveId} ${WHITE}from ${MAGENTA}VAULT ${counter}"
      if ! run_aws glacier delete-archive --vault-name="${vault[counter]}" --account-id="${accountID}" --archive-id="${archiveId}"; then
        # "Not found" means it is already gone, which is what we want
        if [[ $awsError != *ResourceNotFoundException* ]]; then
          echo "$deleted" > "$file.deleted"
          stop_script "Could not delete an archive: ${awsError}"
        fi
      fi
      deleted=$((deleted + 1))
      # Save now and then. Deleting the same archive twice is harmless.
      [[ $((deleted % 50)) -eq 0 ]] && echo "$deleted" > "$file.deleted"
    done < <(tail -n "+$((deleted + 1))" "$file.ids")

    echo "$deleted" > "$file.deleted"
    emptiedAt[counter]=$(date -u +%Y-%m-%dT%H:%M:%S.000Z)
    echo "${emptiedAt[counter]}" > "$file.emptied"
    stage[counter]="vault"
    echo -e "${GREEN}* All archives of VAULT ${counter} are deleted."
  done
}


# AWS refuses to delete a vault until its own count, updated about once a day, shows it
# empty. So right after deleting the archives there is nothing to do but wait.
function delete_vaults () {
  echo ""
  echo -e "${WHITE}* Deleting VAULTS"

  local waiting problems=0 explained=0 archives inventoryDate
  while true; do
    waiting=0
    for ((counter=1; counter <= totalNumberOfVaults; counter++)); do
      [[ ${stage[counter]} == "vault" ]] || continue

      if run_aws glacier delete-vault --vault-name="${vault[counter]}" --account-id="${accountID}" || [[ $awsError == *ResourceNotFoundException* ]]; then
        echo -e "${GREEN}* VAULT ${counter} / ${vault[counter]}: deleted."
        clear_progress "${progressFile[counter]}"
        stage[counter]="deleted"
        continue
      fi

      if [[ $awsError != *"not empty or recently written"* ]]; then
        echo -e "${RED}* VAULT ${counter} / ${vault[counter]}: could not be deleted: ${awsError}"
        stage[counter]="problem"
        problems=$((problems + 1))
        continue
      fi

      # Not ready yet. Look at what AWS counted last, and when.
      archives=0
      inventoryDate=""
      if run_aws glacier describe-vault --vault-name="${vault[counter]}" --account-id="${accountID}" --query '[NumberOfArchives,LastInventoryDate]' --output text; then
        read -r archives inventoryDate <<< "$awsOutput"
        [[ $archives == "None" ]] && archives=0
        [[ $inventoryDate == "None" ]] && inventoryDate=""
      fi

      if was_refilled "$archives" "$inventoryDate" "${emptiedAt[counter]}"; then
        echo -e "${RED}* VAULT ${counter} / ${vault[counter]}: there are ${archives} new archive(s) in it."
        echo -e "${YELLOW}  Something is probably still uploading to it (a NAS backup?). Turn that off, then run this script again."
        stage[counter]="problem"
        problems=$((problems + 1))
        continue
      fi

      waiting=$((waiting + 1))
      echo -e "${YELLOW}* VAULT ${counter} / ${vault[counter]}: empty, waiting for AWS to notice. (AWS last counted it: ${inventoryDate:-never})"
    done

    [[ $waiting -eq 0 ]] && break

    if [[ $explained -eq 0 ]]; then
      echo ""
      echo -e "${WHITE}* This is normal, nothing is wrong. Your archives are deleted, but AWS only updates its own count about once a day,"
      echo -e "${WHITE}  and it won't let go of a vault before that. This can take a day or more."
      echo -e "${WHITE}* You have nothing to do: I will delete the vaults as soon as AWS allows it."
      echo -e "${WHITE}* You can also stop now (Ctrl+C) and run the script again tomorrow, it will continue from here."
      echo ""
      explained=1
    fi
    echo -e "${GRAY}* $(date): next check in 30 minutes..."
    sleep 1800
  done

  if [[ $problems -gt 0 ]]; then
    echo -e "\n${RED}* FINISHED, but ${problems} vault(s) could not be deleted. See above.\n\n\n${NC}"
    exit 1
  fi

  rmdir "$progressDir" 2>/dev/null
  echo -e "${WHITE}* ALL DONE  ** Thank you for using this script. ** Feedback appreciated - fgadot@icloud.com\n\n\n${NC}"
}


###########
# M A I N #
###########
# Work from the script's own folder, so a new run always finds the saved progress
cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1
errorFile=$(mktemp) || exit 1
trap 'rm -f "$errorFile"; tput sgr0' EXIT
trap 'echo -e "\n${YELLOW}* Stopped. Run the script again and it will continue from here.${NC}"; exit 130' INT

tput setab 0
presentation
check_aws_cli
prompt_account_id
list_vaults
initiate_job
check_job_completion
read_job
delete_archives
delete_vaults
