# Creating AWS Access Keys for SuperRange Deployment

This guide walks through creating an IAM user and generating the access keys needed to deploy SuperRange with Terraform and the AWS CLI.

---

## Step 1: Sign In to the AWS Console

Go to [https://console.aws.amazon.com](https://console.aws.amazon.com) and sign in with your AWS account.

---

## Step 2: Navigate to IAM

In the top search bar, type **IAM** and select **IAM** from the results.

---

## Step 3: Create a New User

1. In the left sidebar, click **Users**
2. Click **Create user** (top right)
3. Enter a username (e.g. `superrange-deployer`)
4. Leave **"Provide user access to the AWS Management Console"** unchecked — this is a CLI-only account
5. Click **Next**

---

## Step 4: Set Permissions

1. Select **Attach policies directly**
2. Search for and select **AdministratorAccess**
3. Click **Next**
4. Review and click **Create user**

> **Note:** AdministratorAccess is appropriate for a personal lab account. For a shared or production account, scope this down to EC2, VPC, and IAM permissions only.

---

## Step 5: Generate an Access Key

1. Click on the user you just created
2. Go to the **Security credentials** tab
3. Scroll down to **Access keys** and click **Create access key**
4. Select **Command Line Interface (CLI)** as the use case
5. Click **Next**, then **Create access key**
6. **Download the `.csv` file** or copy both keys — you will not be able to see the secret key again

---

## Step 6: Configure the AWS CLI

On the machine you will deploy from, run:

```bash
aws configure
```

Enter the following when prompted:

```
AWS Access Key ID:     <your access key ID>
AWS Secret Access Key: <your secret access key>
AWS Default region:    us-east-1
Default output format: json
```

Verify it is working:

```bash
aws sts get-caller-identity
```

You should see your account ID and user ARN. If so, you are ready to deploy.

---

## Step 7: Set the Key Pair Variable

SuperRange also needs an EC2 key pair name (for SSH access to deployed instances).

### Option A: AWS Console

1. In the AWS Console, go to **EC2** → **Key Pairs** → **Create key pair**
2. Name it (e.g. `superrange-key`), select **RSA**, format **.pem**
3. Download the `.pem` file and store it somewhere safe (e.g. `~/.ssh/superrange-key.pem`)
4. Set the permissions: `chmod 400 ~/.ssh/superrange-key.pem`

### Option B: AWS CLI

```bash
aws ec2 create-key-pair --key-name superrange-key --query 'KeyMaterial' --output text > ~/.ssh/superrange-key.pem
chmod 400 ~/.ssh/superrange-key.pem
```

> AWS only provides the private key once at creation — it is not stored on their side. Keep the `.pem` file safe.

### Export the key pair name before deploying

```bash
export TF_VAR_aws_key_pair="superrange-key"
```

---

## Step 8: Create the `goad` AWS Profile

GOAD's Terraform configuration expects a named AWS CLI profile called `goad`. Run:

```bash
aws configure --profile goad
```

Enter the same credentials you used in Step 6:

```
AWS Access Key ID:     <your access key ID>
AWS Secret Access Key: <your secret access key>
AWS Default region:    us-east-1
Default output format: json
```

Verify it works:

```bash
aws sts get-caller-identity --profile goad
```

---

## You Are Ready

Return to the [README](./README.md) and follow the deployment steps.
