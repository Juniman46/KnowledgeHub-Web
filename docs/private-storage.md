# 相談写真の非公開ストレージ

本番のActive StorageはS3互換の非公開バケットを使います。開発とテストは引き続きDiskを使います。既存契約で使えるAmazon S3の非公開バケットを優先します。利用できる契約を確認できていないため、既存の保存先がなければCloudflare R2 Standardを第一候補とし、契約や従量課金の有効化はじゅんいちが判断します。

- Amazon S3 Standardは東京リージョンで月額 $0.025/GiB、PUT・COPY・POST・LISTは $0.0047/1,000回、GET等は $0.00037/1,000回が目安です。転送と税が加わる場合があります。既存のAWSアカウントで利用でき、Active StorageのS3アダプターが直接接続します。[AWS料金](https://aws.amazon.com/jp/s3/pricing/) · [東京リージョンの単価資料](https://pages.awscloud.com/rs/112-TZM-766/images/B1-02.pdf#page=64)
- R2 Standardの月次無料枠は保存容量10 GB月、Class A 100万回、Class B 1,000万回で、インターネットへの送信は無料です。超過分はそれぞれ $0.015/GB月、$4.50/100万回、$0.36/100万回です。S3互換APIに接続でき、検証画像1枚は無料枠内に収まる規模です。R2未契約の場合は有効化が必要です。[R2料金](https://developers.cloudflare.com/r2/pricing/) · [R2開始手順](https://developers.cloudflare.com/r2/get-started/)

## 保存先を設定する

**Amazon S3**では、S3コンソールの **Buckets → Create bucket** で専用のGeneral purpose bucketを用意します。**Block all public access** を有効にし、**Object Ownership** を **Bucket owner enforced** のままにします。公開を許可するバケットポリシーやウェブサイト配信を設定せず、Default encryptionは **SSE-S3** のままにします。既存バケットを使う場合も同じ設定を確認します。IAMのアプリ専用資格情報は、対象バケットのARNへの `s3:ListBucket` と、その配下のオブジェクトARNへの `s3:GetObject`、`s3:PutObject`、`s3:DeleteObject` に限定します。[S3バケット作成](https://docs.aws.amazon.com/AmazonS3/latest/userguide/create-bucket-overview.html) · [Railsが必要とするS3権限](https://guides.rubyonrails.org/active_storage_overview.html#amazon-s3-service)

**Cloudflare R2**では、承認済みのアカウントで **Storage & databases → R2 → Overview → Create bucket** を開き、**Standard** を選びます。作成後にバケットの **Settings** で **Public Development URL** が無効で、**Custom Domains** に公開ドメインがないことを確認します。R2の **Overview → Account Details → API Tokens → Manage → Create Account API token** で **Object Read & Write** を選び、対象をこのバケット1つに絞ります。作成時に表示される **Access Key ID** と **Secret Access Key** をRenderに設定します。[R2非公開設定](https://developers.cloudflare.com/r2/buckets/public-buckets/) · [R2認証とトークン](https://developers.cloudflare.com/r2/api/tokens/)

## Renderに接続する

1. Render DashboardでナレハブのWeb Serviceを開き、**Environment → Environment Variables → Edit → Add variable** の順で必要な変数を追加します。認証情報はRenderに直接入力し、Git、PR、チャット、ログには記録しません。

   | 変数 | Amazon S3 | Cloudflare R2 |
   | --- | --- | --- |
   | `STORAGE_S3_BUCKET` | 専用バケット名 | 専用バケット名 |
   | `STORAGE_S3_REGION` | バケットのリージョン。東京なら `ap-northeast-1` | `auto` |
   | `STORAGE_S3_ACCESS_KEY_ID` | アプリ専用のAccess Key ID | R2トークンのAccess Key ID |
   | `STORAGE_S3_SECRET_ACCESS_KEY` | 対応するSecret Access Key | R2トークンのSecret Access Key |
   | `STORAGE_S3_ENDPOINT` | 未設定 | Dashboardに表示されたHTTPSのS3 APIエンドポイント |

2. 自動デプロイを使っている場合は、マージ前に値を確認して **Save only** を選びます。マージ後、対象コミットのデプロイが **Live** になったことを確認します。手動で反映する場合は **Deploys → Manual Deploy → Deploy latest commit** を使います。[Render環境変数](https://render.com/docs/configure-environment-variables) · [Renderデプロイ](https://render.com/docs/deploys) · [R2のS3 APIエンドポイント](https://developers.cloudflare.com/r2/api/s3/api/)

## 本番で保存と永続性を確認する

Shellが使える場合は、対象サービスの **Shell** で架空の設備画像を一度だけ保存します。

```sh
bin/rails runner script/verify_private_storage.rb upload
```

出力された `blob_id`、`sha256`、`bytes`、`unsigned_http_status` と、RenderのデプロイIDを記録します。成功時はRailsで画像を読み出せて、同じオブジェクトへの署名なしGETはHTTP 401または403になります。

**Deploys → Manual Deploy → Restart service** で同じコミットを新しいインスタンスに再デプロイします。**Live** になったら **Shell** で、控えたBlob IDとSHA-256を指定して読み出します。次の引数は控えた値へ置き換えます。

```sh
bin/rails runner script/verify_private_storage.rb read BLOB_ID SHA256
```

二回のデプロイIDが異なり、Blob ID、SHA-256、バイト数が一致することと、署名なしGETが引き続き拒否されることを記録します。再確認では画像を再アップロードしません。証跡を残した後、不要になった検証画像は、そのBlob IDの検証用データに限って削除できます。[Render Shell](https://render.com/docs/ssh) · [同一コミットでの再デプロイ](https://render.com/docs/deploys#restarting-a-service)

FreeのDocker Web Serviceでは **Shell** の代わりに、じゅんいちが **Settings → Build & Deploy → Docker Command** を一時的に使えます。既存値を控え、初回は次のコマンドで検証して、**Logs** から結果を記録します。

Renderの **Docker Command** 欄には、次の例を1行で入力します。`/bin/sh -c` の後ろに続くコマンド全体を引用符で囲むと、Renderはその全体を1つの実行ファイル名として扱い、起動に失敗します。

```text
/bin/sh -c bin/rails db:prepare || exit 1; bin/rails runner script/verify_private_storage.rb upload || echo storage-probe-failed >&2; exec ./bin/thrust ./bin/rails server
```

続けて `upload` を `read BLOB_ID SHA256` に置き換え、同じコミットをデプロイして **Logs** の結果を照合します。確認後は元の **Docker Command** に戻します。通常の起動コマンドが異なる場合は、末尾の `exec` に現在の起動コマンドを使います。[RenderのDocker起動設定](https://render.com/docs/docker#building-from-a-dockerfile)

## #13で追加する配信経路

チームと記録を含むRailsの写真URLを設け、`TeamAccessController` と同じ認証・有効な所属の判定を使います。そのチームの記録にスコープして写真を引き、認可後にRailsが画像を読み出して `Cache-Control: private, no-store` で返します。ブラウザにはバケットURLや署名付きURLへのリダイレクトを返さず、サムネイルにも同じ判定を適用します。Active Storage標準の配信・直アップロードルートは無効です。

未ログイン、未所属、別チーム、退会済みの利用者が、別途入手した写真URLから画像を取得できないことを #13 で検証します。架空データの画像URLを使って、記録IDとチームIDの組み合わせが一致しない場合、サムネイルの直接アクセス、ログアウト後の再アクセスも確認します。[Railsの認証付き配信](https://guides.rubyonrails.org/active_storage_overview.html#authenticated-controllers)
