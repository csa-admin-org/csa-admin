# frozen_string_literal: true

class Members::Shop::OrderItemsController < Members::Shop::BaseController
  before_action :find_order
  before_action :ensure_order_state

  def create
    @item = @order.items.find_or_initialize_by(product_variant_id: product_variant_id) do |i|
      i.quantity = 0
    end
    @item.quantity += 1
    params.permit!

    respond_to do |format|
      if @item.save
        @order.reload
        format.html { redirect_to shop_path }
        format.turbo_stream
      else
        @order.reload
        format.html { render "members/shop/products/index", status: :unprocessable_entity }
        format.turbo_stream do
          if @item.product_variant
            render :create, status: :unprocessable_entity
          else
            head :unprocessable_entity
          end
        end
      end
    end
  end

  private

  def ensure_order_state
    return if @order.cart? && @order.shop_open?

    respond_to do |format|
      format.html { redirect_to shop_path, status: :see_other }
      format.turbo_stream { head :unprocessable_entity }
    end
  end

  def find_order
    @order ||=
      Shop::Order
        .where(delivery: [ current_shop_delivery, next_shop_delivery, *shop_special_deliveries ].compact)
        .where(member_id: current_member.id)
        .includes(items: [ :product, :product_variant ])
        .find(params[:order_id])
  end

  def delivery
    find_order&.delivery
  end
  helper_method :delivery

  def product_variant_id
    params.require(:variant_id)
  end
end
