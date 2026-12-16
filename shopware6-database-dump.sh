#!/usr/bin/env bash
set -o nounset
set -o errexit
set -o errtrace
set -o pipefail
IFS=$'\n\t'

###############################################################################
# Environment
###############################################################################

_ME="$(basename "${0}")"

###############################################################################
# Debug
###############################################################################

# _debug()
#
# Usage:
#   _debug <command> <options>...
#
# Description:
#   Execute a command and print to standard error. The command is expected to
#   print a message and should typically be either `echo`, `printf`, or `cat`.
#
# Example:
#   _debug printf "Debug info. Variable: %s\\n" "$0"
__DEBUG_COUNTER=0
_debug() {
  if ((${_USE_DEBUG:-0}))
  then
    __DEBUG_COUNTER=$((__DEBUG_COUNTER+1))
    {
      # Prefix debug message with "bug (U+1F41B)"
      printf "🐛  %s " "${__DEBUG_COUNTER}"
      "${@}"
      printf "―――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――\\n"
    } 1>&2
  fi
}

###############################################################################
# Error Messages
###############################################################################

_exit_1() {
  {
    printf "%s " "$(tput setaf 1)!$(tput sgr0)"
    "${@}"
  } 1>&2
  exit 1
}
_warn() {
  {
    printf "%s " "$(tput setaf 1)!$(tput sgr0)"
    "${@}"
  } 1>&2
}

###############################################################################
# Help
###############################################################################

_print_help() {
  cat <<HEREDOC
Dumps a Shopware 6 database with a bit of cleanup and a GDPR mode ignoring more data.

Usage:
  ${_ME} [filename.sql] --database db_name --user username --password password [--host 127.0.0.1] [--port 3306] [--gdpr] [--keep-user-data] [--ignore-tables table_a,table_b]
  ${_ME} [filename.sql] -d db_name -u username -l password [-H 127.0.0.1] [-p 3306] [--gdpr] [--keep-user-data] [--ignore-tables table_a,table_b]
  ${_ME} -h | --help

Arguments:
  filename.sql   Set output filename, will be gzipped, dump.sql by default

Options:
  -h --help          Display this help information.
  -d --database      Set database name
  -u --user          Set database user name
  -H --host          Set hostname for database server (default: 127.0.0.1)
  -p --port          Set database server port (default: 3306)
  -l --password      Set password of database user
  --gdpr             Enable GDPR data filtering
  --keep-user-data   Keeping Shopware user tables when --gdpr option is used
  --keep-integrations  Comma-separated list of integration labels to keep when --gdpr option is used (e.g. "Myfactory,Brevo"),
                       the integrations "${_ALWAYS_KEPT_INTEGRATIONS}" are always kept
  --ignore-tables      Comma-separated list of further tables whose rows are left out (e.g. "user_access_key,scheduled_task"),
                       the tables themselves are created empty
HEREDOC
}

###############################################################################
# Options
###############################################################################

# Parse Options ###############################################################

# Initialize program option variables.
_PRINT_HELP=0
_USE_DEBUG=0

# Initialize additional expected option variables.
_OPTION_GDPR=0
_OPTION_KEEP_USER_DATA=0
_OPTION_KEEP_INTEGRATIONS=
_OPTION_IGNORE_TABLES=
_ALWAYS_KEPT_INTEGRATIONS="WW Factory,Playwright,Shopmon"
_DATABASE=
_HOST=127.0.0.1
_PORT=3306
_USER=
_PASSWORD=

__get_option_value() {
  local __arg="${1:-}"
  local __val="${2:-}"

  if [[ -n "${__val:-}" ]] && [[ ! "${__val:-}" =~ ^- ]]
  then
    printf "%s\\n" "${__val}"
  else
    _exit_1 printf "%s requires a valid argument.\\n" "${__arg}"
  fi
}

while ((${#}))
do
  __arg="${1:-}"
  __val="${2:-}"

  case "${__arg}" in
    -h|--help)
      _PRINT_HELP=1
      ;;
    --debug)
      _USE_DEBUG=1
      ;;
    --gdpr)
      _OPTION_GDPR=1
      ;;
    --keep-user-data)
      _OPTION_KEEP_USER_DATA=1
      ;;
    --keep-integrations)
      _OPTION_KEEP_INTEGRATIONS="$(__get_option_value "${__arg}" "${__val:-}")"
      shift
      ;;
    --ignore-tables)
      _OPTION_IGNORE_TABLES="$(__get_option_value "${__arg}" "${__val:-}")"
      shift
      ;;
    -d|--database)
      _DATABASE="$(__get_option_value "${__arg}" "${__val:-}")"
      shift
      ;;
    -u|--user)
      _USER="$(__get_option_value "${__arg}" "${__val:-}")"
      shift
      ;;
    -H|--host)
      _HOST="$(__get_option_value "${__arg}" "${__val:-}")"
      shift
      ;;
    -p|--port)
      _PORT="$(__get_option_value "${__arg}" "${__val:-}")"
      shift
      ;;
    -l|--password)
      _PASSWORD="$(__get_option_value "${__arg}" "${__val:-}")"
      shift
      ;;
    --endopts)
      # Terminate option parsing.
      break
      ;;
    -*)
      _exit_1 printf "Unexpected option: %s\\n" "${__arg}"
      ;;
  esac

  shift
done

###############################################################################
# Program Functions
###############################################################################

_dump() {
  _FILENAME=${1:-dump.sql}

  printf ">> Creating structure dump...\\n"

  _COLUMN_STATISTICS=
  if mysqldump --help | grep "\-\-column-statistics" > /dev/null; then
    _COLUMN_STATISTICS="--column-statistics=0"
  fi

  mysqldump ${_COLUMN_STATISTICS} --no-tablespaces --quick -C --hex-blob --single-transaction --no-data --host=${_HOST} --port=${_PORT} --user=${_USER} --password=${_PASSWORD} ${_DATABASE} \
  | LANG=C LC_CTYPE=C LC_ALL=C sed -e 's/DEFINER[ ]*=[ ]*[^*]*\*/\*/' \
  | LANG=C LC_CTYPE=C LC_ALL=C sed -e '/^ALTER DATABASE/d' \
  > ${_FILENAME}

  _IGNORED_TABLES=()

  if ((_OPTION_GDPR))
  then
    printf ">> Remove GDPR-relevant data\\n"
    _IGNORED_TABLES=(
      acl_user_role
      cart
      consent_log
      customer
      customer_address
      customer_recovery
      customer_tag
      customer_wishlist
      customer_wishlist_product
      document
      document_file
      elasticsearch_index_task
      import_export_file
      import_export_log
      integration
      integration_role
      log_entry
      mcp_tool_result_cache
      message_queue_stats
      messenger_messages
      newsletter_recipient
      newsletter_recipient_tag
      notification
      oauth_auth_code
      oauth_user
      order
      order_address
      order_customer
      order_delivery
      order_delivery_position
      order_line_item
      order_return
      order_return_line_item
      order_tag
      order_transaction
      order_transaction_capture
      order_transaction_capture_refund
      order_transaction_capture_refund_position
      payment_token
      product_review
      product_review_translation
      promotion_individual_code
      promotion_persona_customer
      refresh_token
      sales_channel_api_context
      sales_channel_tracking_customer
      sales_channel_tracking_order
      state_machine_history
      user_recovery
      version
      version_commit
      version_commit_data
      webhook_event_log
      b2b_business_partner
      b2b_components_advanced_product_catalogs
      b2b_components_advanced_product_catalogs_category
      b2b_components_approval_rule
      b2b_components_budget
      b2b_components_budget_notification_recipient
      b2b_components_budget_organization
      b2b_components_budget_organization_sharing
      b2b_components_employee_wishlist
      b2b_components_employee_wishlist_product
      b2b_components_individual_pricing_company_assignment
      b2b_components_individual_pricing_company_assignment_unit
      b2b_components_individual_pricing_computed_cache
      b2b_components_migration_error
      b2b_components_migration_map
      b2b_components_organization
      b2b_components_organization_customer_address
      b2b_components_organization_payment_method
      b2b_components_organization_shipping_method
      b2b_components_pending_order
      b2b_components_pending_order_address
      b2b_components_role
      b2b_components_shopping_list
      b2b_components_shopping_list_line_item
      b2b_components_subscription_budget
      b2b_components_subscription_employee
      b2b_employee
      b2b_employee_account
      b2b_order_employee
      quote
      quote_comment
      quote_delivery
      quote_delivery_position
      quote_document
      quote_employee
      quote_employee_notification_recipient
      quote_history
      quote_line_item
      quote_line_item_history
      quote_notification_recipient
      quote_transaction
      sso_provider_customer
      subscription
      subscription_address
      subscription_cart
      subscription_customer
      subscription_tag_mapping
      swag_delay_action
      swag_sequence_webhook_event_log
      frosh_mail_archive
      frosh_mail_archive_attachment
      klarna_payment_request_log
      payone_payment_card
      payone_payment_mandate
      payone_payment_redirect
      unzer_payment_payment_device
      unzer_payment_transfer_info
      postfinancecheckout_refund
      postfinancecheckout_transaction
      crefo_pay_transaction_refund_history
      crefo_pay_transaction_capture_history
      ww_booking
      ww_booking_slot
      ww_booking_attendee
      ww_trail_email_token
      ww_trail_stop_email
      ww_d365_message
    )

    if ((!_OPTION_KEEP_USER_DATA))
    then
      _IGNORED_TABLES+=(
        user
        user_access_key
        user_config
      )
    fi
  fi

  _IGNORED_TABLES+=('enqueue')
  _IGNORED_TABLES+=('product_keyword_dictionary')
  _IGNORED_TABLES+=('product_search_keyword')

  if [[ -n "${_OPTION_IGNORE_TABLES}" ]]
  then
    printf ">> Leaving out the rows of: %s\\n" "${_OPTION_IGNORE_TABLES}"
    while read -r _TABLE
    do
      _IGNORED_TABLES+=("${_TABLE}")
    done < <(printf "%s\\n" "${_OPTION_IGNORE_TABLES}" | tr ',' '\n')
  fi

  _IGNORED_TABLES_ARGUMENTS=()
  for _TABLE in "${_IGNORED_TABLES[@]}"
  do :
     _IGNORED_TABLES_ARGUMENTS+=("--ignore-table=${_DATABASE}.${_TABLE}")
  done

  printf ">> Creating data dump...\\n"

  mysqldump ${_COLUMN_STATISTICS} --no-tablespaces --no-create-info --skip-triggers --quick -C --hex-blob --single-transaction --host=${_HOST} --port=${_PORT} --user=${_USER} --password=${_PASSWORD} "${_IGNORED_TABLES_ARGUMENTS[@]}" ${_DATABASE} \
    | LANG=C LC_CTYPE=C LC_ALL=C sed -e 's/DEFINER[ ]*=[ ]*[^*]*\*/\*/' \
    | LANG=C LC_CTYPE=C LC_ALL=C sed -e '/^ALTER DATABASE/d' \
    >> ${_FILENAME}

  if ((_OPTION_GDPR))
  then
    _KEPT_INTEGRATIONS="${_ALWAYS_KEPT_INTEGRATIONS}${_OPTION_KEEP_INTEGRATIONS:+,${_OPTION_KEEP_INTEGRATIONS}}"
    # Build SQL IN clause from comma-separated labels
    _INTEGRATION_WHERE=$(echo "${_KEPT_INTEGRATIONS}" | sed "s/[^,]*/'&'/g")

    printf ">> Preserving integrations: %s\\n" "${_KEPT_INTEGRATIONS}"

    mysqldump ${_COLUMN_STATISTICS} --no-tablespaces --no-create-info --skip-triggers --quick -C --hex-blob --single-transaction \
      --host=${_HOST} --port=${_PORT} --user=${_USER} --password=${_PASSWORD} \
      --where="label IN (${_INTEGRATION_WHERE})" \
      ${_DATABASE} integration \
      | LANG=C LC_CTYPE=C LC_ALL=C sed -e 's/DEFINER[ ]*=[ ]*[^*]*\*/\*/' \
      | LANG=C LC_CTYPE=C LC_ALL=C sed -e '/^ALTER DATABASE/d' \
      >> ${_FILENAME}

    mysqldump ${_COLUMN_STATISTICS} --no-tablespaces --no-create-info --skip-triggers --quick -C --hex-blob --single-transaction \
      --host=${_HOST} --port=${_PORT} --user=${_USER} --password=${_PASSWORD} \
      --where="integration_id IN (SELECT id FROM integration WHERE label IN (${_INTEGRATION_WHERE}))" \
      ${_DATABASE} integration_role \
      | LANG=C LC_CTYPE=C LC_ALL=C sed -e 's/DEFINER[ ]*=[ ]*[^*]*\*/\*/' \
      | LANG=C LC_CTYPE=C LC_ALL=C sed -e '/^ALTER DATABASE/d' \
      >> ${_FILENAME}
  fi

  printf ">> Gzipping dump...\\n"
  gzip ${_FILENAME}

  printf ">> Dump created\\n"
}

###############################################################################
# Main
###############################################################################

_main() {
  if ((_PRINT_HELP)) || [[ -z ${_DATABASE} ]]
  then
    _print_help
  else
    _dump "$@"
  fi
}

_main "$@"

