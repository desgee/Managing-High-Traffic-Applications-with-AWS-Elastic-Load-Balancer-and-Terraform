variable "server_port" {
  description = "Port the web server listens on"
  type        = number
  default     = 8080
}

variable "alb_port" {
  description = "Port the ALB listener accepts traffic on"
  type        = number
  default     = 80
}

variable "instance_type" {
  description = "EC2 instance type for the ASG"
  type        = string
  default     = "t2.micro"
}

variable "asg_min_size" {
  description = "Minimum number of EC2 instances in the ASG"
  type        = number
  default     = 2
}

variable "desired_size" {
  description = "Desired number of EC2 instances in the ASG"
  type        = number
  default     = 5
}

variable "asg_max_size" {
  description = "Maximum number of EC2 instances in the ASG"
  type        = number
  default     = 10
}