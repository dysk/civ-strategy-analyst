class ChroniclesController < ApplicationController
  before_action :set_game

  def index
    @chronicles = @game.chronicles.order(created_at: :desc)
  end

  def show
    @chronicle = @game.chronicles.find(params[:id])
  end

  def prompt
    @chronicle = @game.chronicles.find(params[:id])
  end

  def digest
    @chronicle = @game.chronicles.find(params[:id])
  end

  def illustration
    path = IllustrateChronicle.image_path(@game.chronicles.find(params[:id]), params[:index])
    return head :not_found unless File.file?(path)

    send_file path, type: "image/jpeg", disposition: "inline"
  end

  private

  def set_game
    @game = Game.find(params[:game_id])
  end
end
