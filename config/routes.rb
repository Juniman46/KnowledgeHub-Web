Rails.application.routes.draw do
  root "home#index"
  resource :registration, only: %i[new create] do
    get :pending, on: :member
    patch :correct_email, on: :member
  end
  resource :session, only: %i[new create destroy]
  resource :account, only: :show
  resource :email_confirmation, only: :show
  resource :password_reset, only: %i[new create edit update]
  resources :teams, only: [] do
    resource :welcome, only: %i[show create], controller: "team_welcomes"
    resources :records, only: %i[index show] do
      post "replies", to: "records#create_reply", as: :replies
      resources :photos, only: %i[show destroy], controller: "record_photos" do
        get :thumbnail, on: :member
        get :removal, on: :member
      end
      get :ask, on: :collection, to: "consultations#new"
      post :confirm, on: :collection, to: "consultations#confirm"
      post :consult, on: :collection, to: "consultations#create"
      get :share, on: :collection
      resource :progress_note, only: %i[edit update]
      resource :outcome, only: %i[new create]
    end
  end

  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker
end
