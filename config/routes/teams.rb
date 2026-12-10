resources :teams, only: [] do
  resource :welcome, only: %i[show create], controller: "team_welcomes"
  resources :records, only: %i[index show] do
    post "replies", to: "records#create_reply", as: :replies
    post "addenda", to: "records#create_addendum", as: :addenda
    resources :entries, only: [] do
      resource :correction, only: %i[show edit update], controller: "entry_corrections"
      resource :helpful_reaction, only: %i[create destroy]
    end
    resources :photos, only: %i[show destroy], controller: "record_photos" do
      get :thumbnail, on: :member
      get :removal, on: :member
    end
    get :ask, on: :collection, to: "consultations#new"
    post :confirm, on: :collection, to: "consultations#confirm"
    post :consult, on: :collection, to: "consultations#create"
    get :share, on: :collection, to: "direct_shares#new"
    post :polish_share, on: :collection, to: "direct_shares#polish"
    post :confirm_share, on: :collection, to: "direct_shares#confirm"
    post :publish_share, on: :collection, to: "direct_shares#create"
    resource :progress_note, only: %i[edit update]
    resource :consultation_updates, only: :show, controller: "consultation_updates"
    resource :outcome, only: %i[new create] do
      post :preview, on: :member
    end
    resource :withdrawal, only: %i[show destroy], controller: "consultation_withdrawals"
  end
end
