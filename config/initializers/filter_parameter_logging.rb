# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += %i[
  passw email secret token _key crypt salt certificate otp ssn cvv cvc progress_note.body
  confirmation direct_share.body outcome.body proposed_texts proposal_body authorization invite_code
  result_text result_input proposed_result answers supplements
]
Rails.application.config.filter_parameters << /\Aq\z/
