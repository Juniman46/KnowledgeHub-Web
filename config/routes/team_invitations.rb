resources :invitations, only: %i[index create destroy], controller: "team_invitations"
resources :personal_invitations, only: %i[create destroy] do
  post :preview, on: :collection
  get :state, on: :collection
end
