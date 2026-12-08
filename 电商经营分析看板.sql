# 1. 经营总览
CREATE OR REPLACE
VIEW v_monthly_kpi
AS
SELECT f_1.月份,f_1.订单数,f_1.下单用户数,f_1.GMV
FROM(
	SELECT CAST(CONCAT(DATE_FORMAT(o.paid_at,'%Y-%m'),'-01') AS DATE) AS 月份,SUM(o.pay_amount ) AS GMV,COUNT(order_id) AS 订单数,COUNT(DISTINCT o.user_id ) AS 下单用户数
	FROM ecom.orders AS o
	WHERE o.paid_at IS NOT NULL AND o.status IN(1,2,3)
	GROUP BY CAST(CONCAT(DATE_FORMAT(o.paid_at,'%Y-%m'),'-01') AS DATE)
	 ) AS f_1
ORDER BY f_1.月份;

CREATE OR REPLACE
VIEW v_annual_kpi
AS
SELECT f_1.月份,f_1.GMV,
ROUND((f_1.GMV - LAG(f_1.GMV) OVER (ORDER BY f_1.月份))/ LAG(f_1.GMV) OVER (ORDER BY f_1.月份) * 100, 2) AS 环比增长率
FROM(
	SELECT CAST(CONCAT(DATE_FORMAT(o.paid_at,'%Y-%m'),'-01') AS DATE) AS 月份,SUM(o.pay_amount ) AS GMV
	FROM ecom.orders AS o
	WHERE o.paid_at IS NOT NULL AND o.status IN(1,2,3)
	GROUP BY CAST(CONCAT(DATE_FORMAT(o.paid_at,'%Y-%m'),'-01') AS DATE)
	 ) AS f_1
ORDER BY f_1.月份;

CREATE OR REPLACE
VIEW v_category_top3
AS
SELECT f_1.*
FROM (
	SELECT CAST(CONCAT(DATE_FORMAT(o.paid_at,'%Y-%m'),'-01') AS DATE) AS 月份,c.category_name AS 分类,p.product_name AS 商品,SUM(oi.subtotal) AS 销售额,
	ROW_NUMBER() OVER(PARTITION BY CAST(CONCAT(DATE_FORMAT(o.paid_at,'%Y-%m'),'-01') AS DATE),c.category_id ORDER BY SUM(oi.subtotal) DESC) AS 排名
	FROM ecom.categories AS c
	JOIN ecom.products AS p ON c.category_id = p.category_id 
	JOIN ecom.order_items AS oi ON p.product_id = oi.product_id 
	JOIN ecom.orders AS o ON oi.order_id = o.order_id
	WHERE o.paid_at IS NOT NULL AND o.status IN(1,2,3)
	GROUP BY CAST(CONCAT(DATE_FORMAT(o.paid_at,'%Y-%m'),'-01') AS DATE),c.category_id,分类, p.product_id,商品
	 ) AS f_1
WHERE f_1.排名 <=3
ORDER BY f_1.月份,f_1.分类,f_1.排名;
# 2. 转化与留存
CREATE OR REPLACE
VIEW v_funnel
AS
SELECT f_1.时间,f_1.浏览人数,
f_1.加购人数,CONCAT(IFNULL(TRUNCATE(f_1.加购人数/f_1.浏览人数,2)*100,0),'%')AS 加购人数转化率,
f_1.下单人数,CONCAT(IFNULL(TRUNCATE(f_1.下单人数/f_1.浏览人数,2)*100,0),'%') AS 下单人数转化率,
f_1.支付人数,CONCAT(IFNULL(TRUNCATE(f_1.支付人数/f_1.浏览人数,2)*100,0),'%') AS 支付人数转化率
FROM(
	SELECT DATE(ue.event_time) AS 时间,
	COUNT(DISTINCT CASE WHEN ue.event_type = 1 THEN user_id END) AS 浏览人数,
	COUNT(DISTINCT CASE WHEN ue.event_type = 3 THEN user_id END) AS 加购人数,
	COUNT(DISTINCT CASE WHEN ue.event_type = 4 THEN user_id END) AS 下单人数,
	COUNT(DISTINCT CASE WHEN ue.event_type = 5 THEN user_id END) AS 支付人数
	FROM ecom.user_events AS ue
	WHERE ue.event_time IS NOT NULL
	GROUP BY DATE(ue.event_time)
	) AS f_1
ORDER BY f_1.时间;

CREATE OR REPLACE
VIEW v_retention
AS
SELECT DATE(u.register_time) AS 时间,COUNT(DISTINCT u.user_id ) AS 注册人数,COUNT(DISTINCT us.user_id ) AS 留存人数,
CONCAT(IFNULL(TRUNCATE(COUNT(DISTINCT us.user_id )/COUNT(DISTINCT u.user_id ),2)*100,0),'%') AS 留存率
FROM ecom.users AS u
LEFT JOIN ecom.user_events AS us ON u.user_id = us.user_id AND DATE(u.register_time) = DATE_SUB(DATE(us.event_time), INTERVAL 1 DAY)
WHERE u.register_time IS NOT NULL
GROUP BY DATE(u.register_time)
ORDER BY DATE(u.register_time);
# 3. 用户价值
CREATE OR REPLACE
VIEW v_rfm
AS
SELECT f_2.月份,f_2.用户分层,COUNT(f_2.用户id) AS 用户数量
FROM(
	SELECT f_1.月份,f_1.用户id,
	CASE WHEN f_1.总金额百分比排名 < 10 THEN '核心用户'
		 WHEN f_1.总金额百分比排名 < 30 THEN '重要客户'
		 WHEN f_1.总金额百分比排名 < 60 THEN '普通客户'
		 ELSE '长尾客户'
		 END AS 用户分层
	FROM (
		SELECT CAST(CONCAT(DATE_FORMAT(o.paid_at,'%Y-%m'),'-01') AS DATE) AS 月份,o.user_id AS 用户id,SUM(o.pay_amount ) 消费金额,
		(TRUNCATE(CUME_DIST() OVER(PARTITION BY CAST(CONCAT(DATE_FORMAT(o.paid_at,'%Y-%m'),'-01') AS DATE) ORDER BY SUM(o.pay_amount ) DESC),2)*100) AS 总金额百分比排名
		FROM orders AS o
		WHERE o.paid_at IS NOT NULL AND o.status IN(1,2,3)
		GROUP BY CAST(CONCAT(DATE_FORMAT(o.paid_at,'%Y-%m'),'-01') AS DATE),o.user_id
		) AS f_1
	) AS f_2
GROUP BY f_2.月份,f_2.用户分层
ORDER BY f_2.月份;          
             
CREATE OR REPLACE
VIEW v_repurchase
AS
SELECT f_3.时间分层,COUNT(f_3.用户id) AS 人数
FROM (
	SELECT f_2.用户id,
	CASE WHEN f_2.平均购买时间 < 7 THEN '7天以内'
		 WHEN f_2.平均购买时间 < 30 THEN '30天以内'
		 ELSE '30+'
		 END AS 时间分层
	FROM(
		SELECT f_1.用户id,TRUNCATE(AVG(DATEDIFF(f_1.这一次购买时间,f_1.上一次购买时间)),0) AS 平均购买时间
		FROM (
			SELECT o.user_id AS 用户id,o.paid_at AS 这一次购买时间,
			LAG(o.paid_at, 1)  OVER(PARTITION BY user_id ORDER BY o.user_id,o.paid_at) AS 上一次购买时间
			FROM orders AS o
			WHERE o.paid_at IS NOT NULL AND o.status IN(1,2,3)
			) AS f_1
		GROUP BY f_1.用户id
		) AS f_2
WHERE f_2.用户id IS NOT NULL
	  ) AS f_3
GROUP BY f_3.时间分层
ORDER BY f_3.时间分层;
# 4. 售后与节奏
CREATE OR REPLACE
VIEW v_refund
AS
SELECT f_1.月份,f_1.退款原因,f_1.退款金额,CONCAT(TRUNCATE((f_1.退款金额 / f_1.月份总金额)*100,2),'%') AS 占货款百分比
FROM (
	SELECT CAST(CONCAT(DATE_FORMAT(o.paid_at,'%Y-%m'),'-01') AS DATE) AS 月份,r.reason AS 退款原因,SUM(r.amount ) AS 退款金额,
	SUM(SUM(o.pay_amount )) OVER(PARTITION BY CAST(CONCAT(DATE_FORMAT(o.paid_at,'%Y-%m'),'-01') AS DATE)) AS 月份总金额
	FROM orders AS o
	JOIN refunds AS r ON o.order_id = r.order_id
	WHERE o.paid_at IS NOT NULL AND o.status IN(1,2,3,5,6)
	GROUP BY CAST(CONCAT(DATE_FORMAT(o.paid_at,'%Y-%m'),'-01') AS DATE),r.reason 
	 ) AS f_1 
ORDER BY f_1.月份,占货款百分比 DESC;

CREATE OR REPLACE
VIEW v_promo
AS
SELECT f_2.活动,f_2.日均单量,f_2.日均金额,TRUNCATE(f_2.日均金额/f_2.日均单量,2) AS 日均单价
FROM (
	SELECT f_1.活动,
	CASE WHEN f_1.活动 = '促销期' THEN f_1.总单量 / 16
		 WHEN f_1.活动 = '平时' THEN f_1.总单量 / DATEDIFF('2026-12-01','2025-11-01')
		 END AS 日均单量,
	CASE WHEN f_1.活动 = '促销期' THEN f_1.总金额 / 16
		 WHEN f_1.活动 = '平时' THEN f_1.总金额 / DATEDIFF('2026-12-01','2025-11-01')
		 END AS 日均金额
	FROM (
		SELECT
		CASE WHEN DATE(o.paid_at) >= '2025-11-08' AND DATE(o.paid_at) < '2025-11-16' THEN '促销期'
			 WHEN DATE(o.paid_at) >= '2026-06-11' AND DATE(o.paid_at) < '2026-06-19' THEN '促销期'
			 ELSE '平时'
			 END AS 活动,
		COUNT(*) AS 总单量,SUM(o.pay_amount ) AS 总金额,SUM(o.pay_amount )/COUNT(*) AS 总客单价
		FROM orders AS o
		WHERE o.paid_at IS NOT NULL AND o.status IN(1,2,3)
		GROUP BY 活动
		) AS f_1
	 ) AS f_2;