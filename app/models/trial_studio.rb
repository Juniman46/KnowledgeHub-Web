# Fictional examples only. Read the seed's data file without running the importer
# or loading a team's records, photos, members or reactions.
class TrialStudio
  PRESENTATION = {
    "tidy" => { posted: "12/18 16:20", updated: "12/18 16:24", times: [ "12/18 16:22", "12/18 16:24" ] },
    "join" => { posted: "12/18 13:15", updated: "12/18 13:19", times: [ "12/18 13:17", "12/18 13:19" ] },
    "elephant" => { posted: "12/18 10:12", updated: "12/18 10:16" },
    "complaint" => { posted: "12/16 15:38", updated: "12/18 09:42", times: [ "12/18 09:42" ] },
    "machine" => { posted: "12/17 19:20", photo: "trial-machine.jpg", alt: "3番のリフォーマー" },
    "desk" => { posted: "12/17 12:30" },
    "rings" => {
      posted: "12/14 18:18", photo: "trial-rings.jpg", alt: "棚の右側に寄せた青いテープ付きのリング2個",
      result: "【結果】ユイさんの対応メモによると、棚の6個に受付の予備を1個足して、必要な7個がそろいました。\n" \
              "Candyさんによると、青いテープの2個は隣のクラス専用です。",
      supplements: [ "ミナさんによると、棚にはリングが8個ありました。", "ナオさんによると、受付に予備が1個あります。" ]
    },
    "party" => { posted: "12/12 19:15", updated: "12/12 19:19" }
  }.freeze

  def self.examples
    source = Rails.root.join("db/seeds/studio_samples.json").read
    samples = JSON.parse(source, symbolize_names: true).index_by { |item| item.fetch(:id) }
    PRESENTATION.map { |id, fields| samples.fetch(id).merge(fields) }
  end
end
