# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += %i[
  passw email secret token _key crypt salt certificate otp ssn cvv cvc progress_note.body
  confirmation direct_share.body outcome.body proposed_texts proposal_body authorization invite_code
  result_text result_input proposed_result answers supplements
  draft_payload consultation_supplement original_body original_title
  proposed_body proposed_title edited_body edited_title
]
Rails.application.config.filter_parameters << /\Aq\z/

# Rails also uses these filters for Active Record's SQL bind values. Match exact
# field names so related diagnostics such as body sizes remain visible.
Rails.application.config.filter_parameters << /\A(?:body|title|adopted_text|summary_evidence)\z/
