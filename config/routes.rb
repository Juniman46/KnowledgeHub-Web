Rails.application.routes.draw do
  root "home#index"
  get "terms", to: "public_information#terms"
  get "privacy", to: "public_information#privacy"
  get "contact", to: "public_information#contact"
  get "sitemap", to: "public_information#sitemap"
  resource :registration, only: %i[new create] do
    get :pending, on: :member
    patch :correct_email, on: :member
  end
  resource :session, only: %i[new create destroy]
  resource :account, only: :show do
    get :state, on: :member
  end
  resource :trial_studio, only: :show
  resource :personal_trial, only: :create
  resource :invitation_code, only: :create
  resources :personal_invitations, only: :destroy, controller: "received_invitations" do
    post :accept, on: :member
  end
  resource :email_confirmation, only: :show
  resource :password_reset, only: %i[new create edit update]
  draw :teams

  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker
end
