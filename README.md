учётные данные для terraform:

```bash
export YC_TOKEN=$(yc iam create-token)
export YC_CLOUD_ID=$(yc config get cloud-id)
export YC_FOLDER_ID=$(yc config get folder-id)
```

запуск в папке `level6` или `level8`:

```bash
terraform init
terraform plan
terraform apply
```

удаление:

```bash
terraform destroy
```
