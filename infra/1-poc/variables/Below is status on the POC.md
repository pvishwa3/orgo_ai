Below is status on the POC

Foundations
	•	Terraform state backend live (S3 + DynamoDB locks).
	•	VPC with private subnets and Interface VPC Endpoints for SSM/EC2Messages/SSMMessages (+ CloudWatch).
	•	IAM: instance profiles and roles in place; Windows/Image Builder have AmazonSSMManagedInstanceCore.

Windows runtime
	•	Custom Windows AMI built via Image Builder with agent prerequisites (Python + UI automation libs + lightweight agent).
	•	SSM connectivity validated; credential/endpoint issues resolved (VPCE SGs, IMDS).
	•	Warm pool created with hibernation enabled; instances primed and tested.
	•	Baseline performance measured: TTFI ≈ 30s- 50s 

Tooling/Infrastructure hygiene
	•	AWS provider versioning aligned; Terraform validation issues fixed (variables, set indexing, etc.).
	•	Fast Launch: design + CLI checks documented; toggle available if needed later.

Pending Items :
 1. Create the Orchestrator to resume the hiberanated instances and make aviable to run commands
 2. Implement the use computer model to talk windows inances 