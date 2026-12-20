resource :invitation, only: %i[show create destroy]

resources :teams, only: %i[new create] do
  draw :team_invitations
  resource :welcome, only: %i[show create], controller: "team_welcomes"
  resource :trial_epilogue_video, only: :show
  resources :consultation_resolutions, only: %i[index show create destroy]
  resources :records, only: %i[index show] do
    post :search_result, on: :collection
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
    draw :record_posts
    resource :progress_note, only: %i[edit update]
    resource :consultation_updates, only: :show, controller: "consultation_updates"
    resource :outcome, only: %i[new create] do
      post :preview, on: :member
      post :resolve, on: :member
    end
    resource :withdrawal, only: %i[show destroy], controller: "consultation_withdrawals"
  end
end
