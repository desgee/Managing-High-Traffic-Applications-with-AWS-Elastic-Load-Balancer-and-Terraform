###############################################################
# Data source – fetch AZs dynamically so we never hardcode them
###############################################################
data "aws_availability_zones" "all" {}

data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}

data "aws_ami" "amazon_linux_2" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = [
      "amzn2-ami-hvm-*-x86_64-gp2",
      "amzn2-ami-hvm-*-x86_64-gp3"
    ]
  }
}

###############################################################
# Security group – EC2 instances
###############################################################
resource "aws_security_group" "instance" {
  name = "terraform-asg-instance"

  ingress {
    from_port       = var.server_port
    to_port         = var.server_port
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

###############################################################
# Security group – ALB
###############################################################
resource "aws_security_group" "alb" {
  name = "terraform-asg-alb"

  ingress {
    from_port   = var.alb_port
    to_port     = var.alb_port
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_launch_template" "example" {
  name_prefix   = "terraform-asg-example-"
  image_id      = data.aws_ami.amazon_linux_2.id
  instance_type = var.instance_type

  vpc_security_group_ids = [aws_security_group.instance.id]

  user_data = base64encode(<<-EOF
    #!/bin/bash
    mkdir -p /opt/web
    cat > /opt/web/index.html <<'HTML'
    <!DOCTYPE html>
    <html lang="en">
    <head>
      <meta charset="UTF-8" />
      <title>Highly Available Web App</title>
      <style>
        body {
          font-family: Georgia, serif;
          display: flex;
          align-items: center;
          justify-content: center;
          min-height: 100vh;
          margin: 0;
          background: #0f1923;
          color: #f0f0f0;
        }
        .card {
          text-align: center;
          padding: 60px 80px;
          border: 1px solid #2a3a4a;
          border-radius: 8px;
          background: #162030;
          max-width: 640px;
        }
        h1 {
          font-size: 2rem;
          font-weight: normal;
          line-height: 1.4;
          margin: 0 0 24px;
          color: #7eb8f7;
        }
        p {
          font-size: 0.95rem;
          color: #8a9bac;
          margin: 0;
        }
        .host {
          margin-top: 28px;
          font-size: 0.8rem;
          color: #4a6a8a;
          font-family: monospace;
        }
      </style>
    </head>
    <body>
      <div class="card">
        <h1>Deploying a Highly Available Web App on AWS Using Terraform</h1>
        <p>Served via an Application Load Balancer &amp; Auto Scaling Group</p>
        <div class="host">Instance: $(hostname -f)</div>
      </div>
    </body>
    </html>
    HTML

    PORT=${var.server_port}

    if command -v python3 >/dev/null 2>&1; then
      nohup python3 -m http.server "$PORT" --directory /opt/web > /var/log/webserver.log 2>&1 &
    elif command -v python >/dev/null 2>&1; then
      nohup python -m SimpleHTTPServer "$PORT" > /var/log/webserver.log 2>&1 &
    elif command -v busybox >/dev/null 2>&1; then
      nohup busybox httpd -f -p "$PORT" -h /opt/web > /var/log/webserver.log 2>&1 &
    elif command -v nc >/dev/null 2>&1; then
      nohup bash -c 'while true; do printf "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nConnection: close\r\n\r\n%s" "$(cat /opt/web/index.html)" | nc -l -p '"$PORT"' -q 1; done' > /var/log/webserver.log 2>&1 &
    else
      echo "No supported web server runtime found" > /var/log/webserver.log
    fi
    EOF
  )

  lifecycle {
    create_before_destroy = true
  }
}

###############################################################
# Auto Scaling Group
###############################################################
resource "aws_autoscaling_group" "example" {
  vpc_zone_identifier = data.aws_subnets.default.ids
  launch_template {
    id      = aws_launch_template.example.id
    version = "$Latest"
  }

  instance_refresh {
    strategy = "Rolling"

    preferences {
      min_healthy_percentage = 50
    }

    triggers = ["launch_template"]
  }

  min_size = var.asg_min_size
  desired_capacity = var.desired_size
  max_size = var.asg_max_size
  health_check_grace_period = 300

  target_group_arns = [aws_lb_target_group.asg.arn]
  health_check_type = "ELB"

  tag {
    key                 = "Name"
    value               = "terraform-asg-example"
    propagate_at_launch = true
  }
}

###############################################################
# Application Load Balancer
###############################################################
resource "aws_lb" "example" {
  name               = "terraform-asg-example"
  load_balancer_type = "application"
  subnets            = data.aws_subnets.default.ids
  security_groups    = [aws_security_group.alb.id]
}

###############################################################
# Target Group
###############################################################
resource "aws_lb_target_group" "asg" {
  name     = "terraform-asg-example"
  port     = var.server_port
  protocol = "HTTP"
  vpc_id   = data.aws_vpc.default.id

  health_check {
    path                = "/"
    protocol            = "HTTP"
    matcher             = "200"
    interval            = 15
    timeout             = 3
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

###############################################################
# Listener
###############################################################
resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.example.arn
  port              = var.alb_port
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.asg.arn
  }
}

###############################################################
# S3 Backend Configuration
###############################################################

terraform {
  backend "s3" {
    bucket         = "day6-terraform-state-bucket"
    key            = "global/s3/terraform.tfstate"
    region         = "eu-west-2"
    dynamodb_table = "terraform-state-locks"
    encrypt        = true
  }
}